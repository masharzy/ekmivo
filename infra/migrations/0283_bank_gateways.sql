-- 0283: Payment automation Phase 8a, bank gateways with receipt upload (flag BRIOFOLD_PAYMENT_GATEWAYS_ENABLED).
-- Apply to BOTH financial realms after 0282. Owner decision 2026-11-29: start bank payments the Paymently way,
-- without bank SMS: the checkout shows the shop's bank account and the amount; the customer pays and uploads a
-- receipt (0269/0270 proof panel); the shop accepts it in Receipts (shop-confirmed, never SMS-verified).
-- Automatic matching from bank SMS (unique amount) comes later, when real bank SMS samples exist.
-- * Bank providers in the registry (kind bank, type bank), the 14 banks of Paymently's list plus "other bank".
-- * briofold_gateway_bank: the account shown to customers (bank name comes from the provider, or is typed for
--   "other bank"). It is the shop's own public receiving account; it is shown on every checkout of that shop.
-- * briofold_checkout_gateways (0279) gains 'banks': the shop's active, open bank gateways with lines and details.
-- Safe to run twice.
BEGIN;
DO $$BEGIN
 IF to_regprocedure('briofold_checkout_gateways(text)') IS NULL THEN RAISE EXCEPTION '0283 requires 0279'; END IF;
END $$;

INSERT INTO briofold_providers(code,name,kind,types,logo,legacy_method,position) VALUES
 ('abbank','AB Bank','bank','{bank}','',NULL,500),('aibl','Al-Arafah Islami Bank','bank','{bank}','',NULL,510),
 ('bankasia','Bank Asia','bank','{bank}','',NULL,520),('bracbank','BRAC Bank','bank','{bank}','',NULL,530),
 ('citybank','City Bank','bank','{bank}','',NULL,540),('dhakabank','Dhaka Bank','bank','{bank}','',NULL,550),
 ('ebl','Eastern Bank','bank','{bank}','',NULL,560),('ificbank','IFIC Bank','bank','{bank}','',NULL,570),
 ('janatabank','Janata Bank','bank','{bank}','',NULL,580),('midlandbank','Midland Bank','bank','{bank}','',NULL,590),
 ('mtb','Mutual Trust Bank','bank','{bank}','',NULL,600),('primebank','Prime Bank','bank','{bank}','',NULL,610),
 ('pubalibank','Pubali Bank','bank','{bank}','',NULL,620),('ucb','United Commercial Bank','bank','{bank}','',NULL,630),
 ('otherbank','Other bank','bank','{bank}','',NULL,700)
ON CONFLICT(code) DO UPDATE SET name=EXCLUDED.name,kind=EXCLUDED.kind,types=EXCLUDED.types,position=EXCLUDED.position;

CREATE TABLE IF NOT EXISTS briofold_gateway_bank(
 gateway_id uuid PRIMARY KEY REFERENCES briofold_gateways(id),
 bank_name text NOT NULL DEFAULT '' CHECK(length(bank_name)<=80),
 account_name text NOT NULL CHECK(length(btrim(account_name)) BETWEEN 1 AND 120),
 account_number text NOT NULL CHECK(account_number ~ '^[0-9A-Za-z -]{4,34}$'),
 branch text NOT NULL DEFAULT '' CHECK(length(branch)<=80),
 routing_number text NOT NULL DEFAULT '' CHECK(routing_number ~ '^[0-9]{0,9}$'),
 swift text NOT NULL DEFAULT '' CHECK(swift ~ '^([A-Z0-9]{8}|[A-Z0-9]{11})?$'),
 updated_at timestamptz NOT NULL DEFAULT now()
);
REVOKE ALL ON TABLE briofold_gateway_bank FROM PUBLIC;

CREATE OR REPLACE FUNCTION briofold_gateway_bank_json(p_gateway uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=public,pg_temp AS $$
 SELECT jsonb_build_object('bank_name',CASE WHEN g.provider='otherbank' THEN b.bank_name ELSE p.name END,
  'account_name',b.account_name,'account_number',b.account_number,'branch',b.branch,'routing_number',b.routing_number,'swift',b.swift)
 FROM briofold_gateway_bank b JOIN briofold_gateways g ON g.id=b.gateway_id JOIN briofold_providers p ON p.code=g.provider
 WHERE b.gateway_id=p_gateway
$$;

CREATE OR REPLACE FUNCTION briofold_gateway_bank_set(p_workspace uuid,p_environment text,p_id uuid,p_body jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=public,pg_temp AS $$
DECLARE g briofold_gateways; pr briofold_providers;
BEGIN
 IF NOT briofold_gateway_scope(p_workspace,p_environment) THEN RETURN NULL; END IF;
 SELECT * INTO g FROM briofold_gateways WHERE id=p_id AND workspace_id=p_workspace AND environment=p_environment AND deleted_at IS NULL FOR UPDATE;
 IF g.id IS NULL THEN RAISE EXCEPTION 'gateway not found' USING ERRCODE='P7204'; END IF;
 SELECT * INTO pr FROM briofold_providers WHERE code=g.provider;
 IF pr.kind<>'bank' OR jsonb_typeof(p_body)<>'object' OR EXISTS(SELECT 1 FROM jsonb_object_keys(p_body) k
   WHERE k NOT IN ('bank_name','account_name','account_number','branch','routing_number','swift')) THEN
  RAISE EXCEPTION 'invalid gateway' USING ERRCODE='P7201'; END IF;
 IF g.provider='otherbank' AND length(btrim(COALESCE(p_body->>'bank_name','')))=0 THEN RAISE EXCEPTION 'invalid gateway' USING ERRCODE='P7201'; END IF;
 BEGIN
  INSERT INTO briofold_gateway_bank(gateway_id,bank_name,account_name,account_number,branch,routing_number,swift)
  VALUES(g.id,btrim(COALESCE(p_body->>'bank_name','')),btrim(COALESCE(p_body->>'account_name','')),btrim(COALESCE(p_body->>'account_number','')),
   btrim(COALESCE(p_body->>'branch','')),btrim(COALESCE(p_body->>'routing_number','')),upper(btrim(COALESCE(p_body->>'swift',''))))
  ON CONFLICT(gateway_id) DO UPDATE SET bank_name=EXCLUDED.bank_name,account_name=EXCLUDED.account_name,
   account_number=EXCLUDED.account_number,branch=EXCLUDED.branch,routing_number=EXCLUDED.routing_number,swift=EXCLUDED.swift,updated_at=now();
 EXCEPTION WHEN check_violation THEN RAISE EXCEPTION 'invalid gateway' USING ERRCODE='P7201';
 END;
 UPDATE briofold_gateways SET version=version+1,updated_at=now() WHERE id=g.id RETURNING * INTO g;
 RETURN briofold_gateway_json(g);
END $$;

-- Bank gateways a checkout offers: active, not paused, amount within min/max, details filled in; only while
-- the checkout is open. Lines as for wallets (charge/discount are shown; the shop confirms the receipt).
CREATE OR REPLACE FUNCTION briofold_checkout_banks(p_workspace uuid,p_environment text,p_amount bigint,p_state text) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=public,pg_temp AS $$
 SELECT CASE WHEN p_state NOT IN ('requires_payer','awaiting_payment') THEN '[]'::jsonb ELSE COALESCE((
  SELECT jsonb_agg(jsonb_build_object('gateway_id',g.id,'provider',g.provider,'display_name',g.display_name,'has_qr',g.qr_object_key IS NOT NULL,
    'bank',briofold_gateway_bank_json(g.id),
    'lines',jsonb_build_object('amount_minor',p_amount,
      'discount_minor',GREATEST((q->>'discount_minor')::bigint-(q->>'charge_minor')::bigint,0),
      'charge_minor',GREATEST((q->>'charge_minor')::bigint-(q->>'discount_minor')::bigint,0),
      'payable_minor',(q->>'payable_minor')::bigint)) ORDER BY g.position,g.created_at)
  FROM briofold_gateways g JOIN briofold_providers p ON p.code=g.provider AND p.kind='bank'
  JOIN briofold_gateway_bank b ON b.gateway_id=g.id
  CROSS JOIN LATERAL briofold_gateway_payable(p_amount,g.fixed_discount_minor,g.percent_discount_bp,g.fixed_charge_minor,g.percent_charge_bp) q
  WHERE g.workspace_id=p_workspace AND g.environment=p_environment AND g.deleted_at IS NULL AND g.status='active'
   AND NOT briofold_gateway_paused(g) AND (g.min_amount_minor IS NULL OR p_amount>=g.min_amount_minor)
   AND (g.max_amount_minor IS NULL OR p_amount<=g.max_amount_minor) AND (q->>'payable_minor')::bigint>=1),'[]'::jsonb) END
$$;

-- gateway_json (0278) gains kind and bank details; checkout data (0279) gains 'banks'.
DO $$
DECLARE def text;
BEGIN
 def:=pg_get_functiondef('briofold_gateway_json(briofold_gateways)'::regprocedure);
 IF position('briofold_gateway_bank_json' IN def)=0 THEN
  IF position('''paused_now'',briofold_gateway_paused(g),' IN def)=0 THEN RAISE EXCEPTION '0283: gateway_json is not the 0278 version'; END IF;
  EXECUTE replace(def,'''paused_now'',briofold_gateway_paused(g),','''paused_now'',briofold_gateway_paused(g),''kind'',p.kind,''bank'',briofold_gateway_bank_json(g.id),');
 END IF;
 def:=pg_get_functiondef('briofold_checkout_gateways(text)'::regprocedure);
 IF position('''banks''' IN def)=0 THEN
  IF position('''gateways'',items,''attempt'',locked)' IN def)=0 THEN RAISE EXCEPTION '0283: checkout_gateways is not the 0279 version'; END IF;
  EXECUTE replace(def,'''gateways'',items,''attempt'',locked)','''gateways'',items,''attempt'',locked,''banks'',briofold_checkout_banks(t.workspace_id,t.environment,i.amount_minor,pg05_intent_state(t.workspace_id,t.environment,t.intent_id)))');
 END IF;
END $$;

REVOKE ALL ON FUNCTION briofold_gateway_bank_json(uuid),briofold_gateway_bank_set(uuid,text,uuid,jsonb),
 briofold_checkout_banks(uuid,text,bigint,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION briofold_gateway_bank_set(uuid,text,uuid,jsonb) TO ekmivo_finance_reader;
COMMIT;
