-- 0279: Payment automation Phase 5a, gateway charge/discount as separate lines + public checkout
-- gateway information (flag BRIOFOLD_PAYMENT_GATEWAYS_ENABLED). Apply to BOTH financial realms after 0278.
-- Owner decision 2026-11-29: the order is paid at its own amount. With a 2% charge on a 1000 Tk order the
-- customer sends 1020; 1000 is allocated to the order and 20 stays on the payment as the "gateway charge"
-- line. With a discount the customer sends less (980) and the order is still paid; the 20 is a
-- "gateway discount" line.
-- * Attempt: base_amount_minor (the order amount), charge_minor / discount_minor (net, one of them 0) and
--   amount_minor = what the customer must send. Set when the customer picks a number, from the gateway of
--   that number, so later edits do not change a running checkout. Gateways without charge/discount (every
--   gateway today) give amount = base, as before.
-- * pg07_match: allocation = received (capped at payable) minus the charge line.
-- * pg05_intent_state: completed when allocations plus the discount of a paid attempt reach the amount.
-- * briofold_checkout_gateways(token digest): what the checkout page needs to show per number, and for the
--   picked number the lines, window end and verification method. No phone numbers (suffix only, as 0098).
-- Existing functions are edited in place by checked text replace. Safe to run twice.
BEGIN;
DO $$BEGIN
 IF NOT EXISTS(SELECT 1 FROM information_schema.columns WHERE table_name='payment_attempts' AND column_name='verify_method')
  OR to_regprocedure('pg98_checkout_accounts(text)') IS NULL OR to_regprocedure('briofold_proof_checkout(text)') IS NULL THEN
  RAISE EXCEPTION '0279 requires 0098, 0265 and 0278'; END IF;
END $$;

ALTER TABLE payment_attempts ADD COLUMN IF NOT EXISTS base_amount_minor bigint;
ALTER TABLE payment_attempts ADD COLUMN IF NOT EXISTS charge_minor bigint NOT NULL DEFAULT 0;
ALTER TABLE payment_attempts ADD COLUMN IF NOT EXISTS discount_minor bigint NOT NULL DEFAULT 0;
DO $$BEGIN
 IF NOT EXISTS(SELECT 1 FROM pg_constraint WHERE conname='payment_attempts_lines_check') THEN
  ALTER TABLE payment_attempts ADD CONSTRAINT payment_attempts_lines_check CHECK(
   charge_minor>=0 AND discount_minor>=0 AND (charge_minor=0 OR discount_minor=0)
   AND charge_minor<amount_minor
   AND (base_amount_minor IS NULL OR amount_minor=base_amount_minor+charge_minor-discount_minor));
 END IF;
END $$;

-- Runs before the tolerance trigger (names sort: amount < tolerance < verification), so tolerance and the
-- matcher work on what the customer must send.
CREATE OR REPLACE FUNCTION briofold_attempt_amount() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=public,pg_temp AS $$
DECLARE g briofold_gateways; q jsonb; net bigint;
BEGIN
 NEW.base_amount_minor:=NEW.amount_minor; NEW.charge_minor:=0; NEW.discount_minor:=0;
 SELECT gw.* INTO g FROM briofold_gateway_accounts m JOIN briofold_gateways gw ON gw.id=m.gateway_id
 WHERE m.account_id=NEW.receiving_account_id AND m.workspace_id=NEW.workspace_id AND m.environment=NEW.environment
  AND gw.deleted_at IS NULL;
 IF g.id IS NULL OR (g.fixed_discount_minor=0 AND g.percent_discount_bp=0 AND g.fixed_charge_minor=0 AND g.percent_charge_bp=0) THEN
  RETURN NEW;
 END IF;
 q:=briofold_gateway_payable(NEW.amount_minor,g.fixed_discount_minor,g.percent_discount_bp,g.fixed_charge_minor,g.percent_charge_bp);
 IF (q->>'payable_minor')::bigint<1 THEN
  RAISE EXCEPTION 'receiving account unavailable' USING ERRCODE='23514';
 END IF;
 net:=(q->>'charge_minor')::bigint-(q->>'discount_minor')::bigint;
 NEW.charge_minor:=GREATEST(net,0); NEW.discount_minor:=GREATEST(-net,0);
 NEW.amount_minor:=(q->>'payable_minor')::bigint;
 RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS briofold_attempt_amount ON payment_attempts;
CREATE TRIGGER briofold_attempt_amount BEFORE INSERT ON payment_attempts
 FOR EACH ROW EXECUTE FUNCTION briofold_attempt_amount();

-- Discount line of the attempt that was paid by a verified SMS payment (0 when none).
CREATE OR REPLACE FUNCTION briofold_intent_discount(p_workspace uuid,p_environment text,p_intent uuid) RETURNS bigint
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=public,pg_temp AS $$
 SELECT COALESCE(max(a.discount_minor),0) FROM payment_attempts a
 WHERE a.workspace_id=p_workspace AND a.environment=p_environment AND a.intent_id=p_intent AND a.discount_minor>0
  AND EXISTS(SELECT 1 FROM financial_payments f WHERE f.workspace_id=a.workspace_id AND f.environment=a.environment AND f.attempt_id=a.id)
$$;

DO $$
DECLARE def text; alloc text:='LEAST(o.amount_minor,a.amount_minor)'; done text:='a.intent_id=i.id)>=i.amount_minor';
BEGIN
 def:=pg_get_functiondef('pg07_match(uuid,bigint)'::regprocedure);
 IF position('a.amount_minor)-a.charge_minor' IN def)=0 THEN
  IF position('auto_pending_above_limit' IN def)=0 OR (length(def)-length(replace(def,alloc,'')))/length(alloc)<>1 THEN
   RAISE EXCEPTION '0279: pg07_match is not the expected 0278 version'; END IF;
  EXECUTE replace(def,alloc,alloc||'-a.charge_minor');
 END IF;
 def:=pg_get_functiondef('pg05_intent_state(uuid,text,uuid)'::regprocedure);
 IF position('briofold_intent_discount' IN def)=0 THEN
  IF position('briofold_attempt_window_over' IN def)=0 OR (length(def)-length(replace(def,done,'')))/length(done)<>1 THEN
   RAISE EXCEPTION '0279: pg05_intent_state is not the expected 0278 version'; END IF;
  EXECUTE replace(def,done,'a.intent_id=i.id)+briofold_intent_discount(i.workspace_id,i.environment,i.id)>=i.amount_minor');
 END IF;
END $$;

-- What the customer must send, line by line, for one attempt.
CREATE OR REPLACE FUNCTION briofold_attempt_lines(a payment_attempts) RETURNS jsonb
LANGUAGE sql STABLE SET search_path=public,pg_temp AS $$
 SELECT jsonb_build_object('amount_minor',COALESCE(a.base_amount_minor,a.amount_minor),
  'charge_minor',a.charge_minor,'discount_minor',a.discount_minor,'payable_minor',a.amount_minor)
$$;

-- Public checkout page: per offered number its gateway (name, type, logo, QR, verification method, paused,
-- limits, lines) and, once a number is picked, that attempt's lines, window end and method.
CREATE OR REPLACE FUNCTION briofold_checkout_gateways(p_digest text) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=public,pg_temp AS $$
DECLARE t pg05_checkout_tokens; i payment_intents; a payment_attempts; items jsonb; locked jsonb:=NULL;
BEGIN
 t:=briofold_proof_checkout(p_digest);
 IF t.intent_id IS NULL THEN RETURN NULL; END IF;
 SELECT * INTO i FROM payment_intents WHERE workspace_id=t.workspace_id AND environment=t.environment AND id=t.intent_id;
 SELECT coalesce(jsonb_agg(jsonb_build_object(
   'account_id',x->>'id','method',x->>'method','suffix',x->>'suffix',
   'gateway_id',g.id,'provider',g.provider,'provider_name',p.name,'logo',p.logo,'type',g.gateway_type,
   'display_name',g.display_name,'has_qr',g.qr_object_key IS NOT NULL,'verify_method',g.verify_method,
   'payment_window_minutes',g.payment_window_minutes,
   'paused',briofold_gateway_paused(g),'pause_end',CASE WHEN briofold_gateway_paused(g) THEN to_char(g.pause_end,'HH24:MI') END,
   'reason',CASE WHEN g.status<>'active' THEN 'DISABLED' WHEN briofold_gateway_paused(g) THEN 'PAUSED'
     WHEN g.min_amount_minor IS NOT NULL AND i.amount_minor<g.min_amount_minor THEN 'BELOW_MINIMUM'
     WHEN g.max_amount_minor IS NOT NULL AND i.amount_minor>g.max_amount_minor THEN 'ABOVE_MAXIMUM'
     WHEN (q->>'payable_minor')::bigint<1 THEN 'PAYABLE_NOT_POSITIVE'
     WHEN briofold_account_limit_reason((x->>'id')::uuid,(q->>'payable_minor')::bigint) IS NOT NULL THEN 'LIMIT_REACHED' END,
   'lines',q) ORDER BY g.position,x->>'method',x->>'id'),'[]'::jsonb) INTO items
 FROM jsonb_array_elements(pg98_checkout_accounts(p_digest)) x
 JOIN briofold_gateway_accounts m ON m.account_id=(x->>'id')::uuid AND m.workspace_id=t.workspace_id AND m.environment=t.environment
 JOIN briofold_gateways g ON g.id=m.gateway_id AND g.deleted_at IS NULL
 JOIN briofold_providers p ON p.code=g.provider
 CROSS JOIN LATERAL (SELECT CASE WHEN g.fixed_discount_minor=0 AND g.percent_discount_bp=0 AND g.fixed_charge_minor=0 AND g.percent_charge_bp=0
   THEN jsonb_build_object('amount_minor',i.amount_minor,'discount_minor',0,'charge_minor',0,'payable_minor',i.amount_minor)
   ELSE (SELECT jsonb_build_object('amount_minor',i.amount_minor,
     'discount_minor',GREATEST((r->>'discount_minor')::bigint-(r->>'charge_minor')::bigint,0),
     'charge_minor',GREATEST((r->>'charge_minor')::bigint-(r->>'discount_minor')::bigint,0),
     'payable_minor',(r->>'payable_minor')::bigint)
    FROM briofold_gateway_payable(i.amount_minor,g.fixed_discount_minor,g.percent_discount_bp,g.fixed_charge_minor,g.percent_charge_bp) r) END q) qq;
 SELECT * INTO a FROM payment_attempts WHERE workspace_id=t.workspace_id AND environment=t.environment AND intent_id=t.intent_id
  ORDER BY issued_at DESC LIMIT 1;
 IF a.id IS NOT NULL THEN
  SELECT briofold_attempt_lines(a)||jsonb_build_object('account_id',a.receiving_account_id,'method',a.method,
    'verify_method',a.verify_method,'window_end',a.window_end,'pending_enabled',a.pending_enabled,
    'gateway_id',g.id,'type',g.gateway_type,'display_name',g.display_name,'logo',p.logo,'has_qr',g.qr_object_key IS NOT NULL)
   INTO locked
  FROM (SELECT 1) one
  LEFT JOIN briofold_gateway_accounts m ON m.account_id=a.receiving_account_id AND m.workspace_id=a.workspace_id AND m.environment=a.environment
  LEFT JOIN briofold_gateways g ON g.id=m.gateway_id
  LEFT JOIN briofold_providers p ON p.code=g.provider;
 END IF;
 RETURN jsonb_build_object('state',pg05_intent_state(t.workspace_id,t.environment,t.intent_id),'gateways',items,'attempt',locked);
END $$;

REVOKE ALL ON FUNCTION briofold_attempt_amount(),briofold_intent_discount(uuid,text,uuid),
 briofold_attempt_lines(payment_attempts),briofold_checkout_gateways(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION briofold_checkout_gateways(text) TO ekmivo_finance_reader;
COMMIT;
