-- 0284: Payment automation Phase 10a, balance chain against fake SMS (flag BRIOFOLD_BALANCE_CHAIN_ENABLED on the API).
-- Apply to BOTH financial realms after 0283. Owner 2026-11-29: every wallet SMS (received, cash out, payment)
-- states the balance, so the balances of one phone SIM and wallet form a chain. A receipt whose balance is not
-- the previous balance plus its amount was probably not sent by the wallet (someone can name a sender "bKash").
-- * briofold_balance_points: balance, amount (NULL when it is not a payment received) and time per SMS, per
--   phone, SIM and wallet. Only these numbers are kept.
-- * briofold_balance_check(receipt): consistent / inconsistent / unknown (no balance or no earlier point).
-- * Gateway setting balance_check: off (default, nothing changes) / warn (listed for the shop) / pending (a
--   receipt that is not consistent is never completed automatically; it goes to Pending as 'balance_check').
--   Copied onto each attempt like the other settings (0278).
-- pg07_match, the TrxID check and the underpaid-tolerance path are edited in place (checked). Safe to run twice.
BEGIN;
DO $$BEGIN
 IF to_regprocedure('briofold_checkout_banks(uuid,text,bigint,text)') IS NULL THEN RAISE EXCEPTION '0284 requires 0283'; END IF;
END $$;

CREATE TABLE IF NOT EXISTS briofold_balance_points(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 workspace_id uuid NOT NULL,
 environment text NOT NULL CHECK(environment IN ('sandbox','live')),
 phone_id uuid NOT NULL,
 binding text NOT NULL CHECK(binding ~ '^sms:[a-z0-9]{1,16}$'),
 method text NOT NULL,
 at timestamptz NOT NULL,
 balance_minor bigint NOT NULL CHECK(balance_minor BETWEEN 0 AND 100000000000),
 delta_minor bigint CHECK(delta_minor IS NULL OR delta_minor>0),
 reference_hmac char(64) UNIQUE,
 created_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
CREATE INDEX IF NOT EXISTS briofold_balance_points_chain ON briofold_balance_points(phone_id,binding,method,created_at);
REVOKE ALL ON TABLE briofold_balance_points FROM PUBLIC;

CREATE OR REPLACE FUNCTION briofold_balance_point_add(p_phone uuid,p_binding text,p_method text,p_at timestamptz,
 p_balance bigint,p_delta bigint,p_reference text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path=public,pg_temp AS $$
DECLARE ph pg06_phones;
BEGIN
 SELECT * INTO ph FROM pg06_phones WHERE id=p_phone AND revoked_at IS NULL AND deleted_at IS NULL;
 IF ph.id IS NULL OR NOT (p_method=ANY(briofold_mfs_methods())) OR p_at IS NULL OR p_at>now()+interval '5 minutes'
  OR (p_reference IS NOT NULL AND p_reference !~ '^[a-f0-9]{64}$') THEN RETURN; END IF;
 INSERT INTO briofold_balance_points(workspace_id,environment,phone_id,binding,method,at,balance_minor,delta_minor,reference_hmac)
 VALUES(ph.workspace_id,ph.environment,p_phone,p_binding,p_method,p_at,p_balance,p_delta,p_reference)
 ON CONFLICT(reference_hmac) DO NOTHING;
END $$;

CREATE OR REPLACE FUNCTION briofold_balance_check(o financial_receipt_observations) RETURNS text
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=public,pg_temp AS $$
DECLARE p briofold_balance_points; prev briofold_balance_points;
BEGIN
 IF o.provider_reference_hmac IS NULL THEN RETURN 'unknown'; END IF;
 SELECT * INTO p FROM briofold_balance_points WHERE reference_hmac=o.provider_reference_hmac
  AND workspace_id=o.workspace_id AND environment=o.environment;
 IF p.id IS NULL THEN RETURN 'unknown'; END IF;
 SELECT * INTO prev FROM briofold_balance_points WHERE phone_id=p.phone_id AND binding=p.binding AND method=p.method
  AND created_at<p.created_at ORDER BY created_at DESC LIMIT 1;
 IF prev.id IS NULL THEN RETURN 'unknown'; END IF;
 RETURN CASE WHEN p.balance_minor=prev.balance_minor+o.amount_minor THEN 'consistent' ELSE 'inconsistent' END;
END $$;

ALTER TABLE briofold_gateways ADD COLUMN IF NOT EXISTS balance_check text NOT NULL DEFAULT 'off';
ALTER TABLE payment_attempts ADD COLUMN IF NOT EXISTS balance_check text NOT NULL DEFAULT 'off';
DO $$BEGIN
 IF NOT EXISTS(SELECT 1 FROM pg_constraint WHERE conname='briofold_gateways_balance_check_check') THEN
  ALTER TABLE briofold_gateways ADD CONSTRAINT briofold_gateways_balance_check_check CHECK(balance_check IN ('off','warn','pending'));
 END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_constraint WHERE conname='payment_attempts_balance_check_check') THEN
  ALTER TABLE payment_attempts ADD CONSTRAINT payment_attempts_balance_check_check CHECK(balance_check IN ('off','warn','pending'));
 END IF;
END $$;
ALTER TABLE briofold_review_cases DROP CONSTRAINT IF EXISTS briofold_review_cases_kind_check;
ALTER TABLE briofold_review_cases ADD CONSTRAINT briofold_review_cases_kind_check
 CHECK(kind IN ('underpaid','overpaid','ambiguous','exact','above_limit','balance_check'));

-- Settings: copied onto the attempt (0278 trigger), saved from the gateway body, shown in gateway JSON.
DO $$
DECLARE def text;
BEGIN
 def:=pg_get_functiondef('briofold_attempt_verification()'::regprocedure);
 IF position('NEW.balance_check' IN def)=0 THEN
  IF position(' NEW.verify_method:=g.verify_method;' IN def)=0 THEN RAISE EXCEPTION '0284: attempt_verification is not the 0278 version'; END IF;
  EXECUTE replace(def,' NEW.verify_method:=g.verify_method;',' NEW.verify_method:=g.verify_method;
 NEW.balance_check:=g.balance_check;');
 END IF;
 def:=pg_get_functiondef('briofold_gateway_json(briofold_gateways)'::regprocedure);
 IF position('''balance_check''' IN def)=0 THEN
  IF position('''paused_now'',briofold_gateway_paused(g),' IN def)=0 THEN RAISE EXCEPTION '0284: gateway_json is not the 0283 version'; END IF;
  EXECUTE replace(def,'''paused_now'',briofold_gateway_paused(g),','''paused_now'',briofold_gateway_paused(g),''balance_check'',g.balance_check,');
 END IF;
 def:=pg_get_functiondef('briofold_gateway_save(uuid,text,uuid,jsonb,bigint)'::regprocedure);
 IF position('balance_check' IN def)=0 THEN
  IF position('''pause_enabled'',''pause_start'',''pause_end'')' IN def)=0 OR position(' PERFORM briofold_gateway_set_verification(g.id,p_body);' IN def)=0 THEN
   RAISE EXCEPTION '0284: gateway_save is not the 0278 version'; END IF;
  def:=replace(def,'''pause_enabled'',''pause_start'',''pause_end'')','''pause_enabled'',''pause_start'',''pause_end'',''balance_check'')');
  def:=replace(def,' PERFORM briofold_gateway_set_verification(g.id,p_body);',' PERFORM briofold_gateway_set_verification(g.id,p_body);
 BEGIN
  UPDATE briofold_gateways SET balance_check=COALESCE(p_body->>''balance_check'',''off'') WHERE id=g.id;
 EXCEPTION WHEN check_violation THEN RAISE EXCEPTION ''invalid gateway'' USING ERRCODE=''P7201'';
 END;');
  EXECUTE def;
 END IF;
END $$;

-- Matching: a receipt that is not consistent on a 'pending' attempt goes to Pending, never automatic.
DO $$
DECLARE def text; anchor text:=' SELECT i.id INTO locked_intent FROM payment_intents i';
 block text:=$b$ IF a.balance_check='pending' AND briofold_balance_check(o)<>'consistent' THEN
  UPDATE pg07_receipt_results SET status='unmatched',reason='balance_check_failed',processed_at=now() WHERE observation_id=o_id;
  INSERT INTO briofold_review_cases(workspace_id,environment,observation_id,kind,suggested_intent_id,received_amount_minor,expected_amount_minor)
  VALUES(o.workspace_id,o.environment,o.id,'balance_check',a.intent_id,o.amount_minor,a.amount_minor) ON CONFLICT(observation_id) DO NOTHING;
  RETURN 'unmatched';
 END IF;
$b$;
 old_trx text:='  AND (a.auto_pending_above_minor IS NULL OR o.amount_minor<=a.auto_pending_above_minor) THEN';
 old_under text:=' IF a.auto_pending_above_minor IS NOT NULL AND o.amount_minor>a.auto_pending_above_minor THEN RETURN false; END IF;';
BEGIN
 def:=pg_get_functiondef('pg07_match(uuid,bigint)'::regprocedure);
 IF position('balance_check_failed' IN def)=0 THEN
  IF position('auto_pending_above_limit' IN def)=0 OR (length(def)-length(replace(def,anchor,'')))/length(anchor)<>1 THEN
   RAISE EXCEPTION '0284: pg07_match is not the expected 0279 version'; END IF;
  EXECUTE replace(def,anchor,block||anchor);
 END IF;
 def:=pg_get_functiondef('briofold_proof_trx_check(uuid,text,uuid)'::regprocedure);
 IF position('briofold_balance_check' IN def)=0 THEN
  IF (length(def)-length(replace(def,old_trx,'')))/length(old_trx)<>1 THEN RAISE EXCEPTION '0284: trx check is not the 0278 version'; END IF;
  EXECUTE replace(def,old_trx,'  AND (a.auto_pending_above_minor IS NULL OR o.amount_minor<=a.auto_pending_above_minor)
  AND (a.balance_check<>''pending'' OR briofold_balance_check(o)=''consistent'') THEN');
 END IF;
 def:=pg_get_functiondef('briofold_underpaid_auto(financial_receipt_observations)'::regprocedure);
 IF position('briofold_balance_check' IN def)=0 THEN
  IF position(old_under IN def)=0 THEN RAISE EXCEPTION '0284: underpaid_auto is not the 0278 version'; END IF;
  EXECUTE replace(def,old_under,old_under||'
 IF a.balance_check=''pending'' AND briofold_balance_check(o)<>''consistent'' THEN RETURN false; END IF;');
 END IF;
END $$;

-- Shop's list of receipts whose balance does not follow (last 30 days), for 'warn' and for checking.
CREATE OR REPLACE FUNCTION briofold_balance_warnings(p_workspace uuid,p_environment text) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=public,pg_temp AS $$
BEGIN
 IF NOT briofold_gateway_scope(p_workspace,p_environment) THEN RETURN NULL; END IF;
 RETURN jsonb_build_object('items',COALESCE((SELECT jsonb_agg(jsonb_build_object('id',o.id,'method',o.method,'amount_minor',o.amount_minor,
   'received_at',COALESCE(o.original_transaction_at,o.created_at),'account_suffix',a.display_suffix,
   'paid',EXISTS(SELECT 1 FROM financial_payments f WHERE f.workspace_id=o.workspace_id AND f.environment=o.environment AND f.observation_id=o.id))
   ORDER BY COALESCE(o.original_transaction_at,o.created_at) DESC)
  FROM financial_receipt_observations o
  JOIN briofold_balance_points p ON p.reference_hmac=o.provider_reference_hmac AND p.workspace_id=o.workspace_id
  LEFT JOIN financial_receiving_accounts a ON a.id=o.receiving_account_id
  WHERE o.workspace_id=p_workspace AND o.environment=p_environment AND o.direction='incoming'
   AND COALESCE(o.original_transaction_at,o.created_at)>now()-interval '30 days' AND briofold_balance_check(o)='inconsistent'),'[]'::jsonb));
END $$;

REVOKE ALL ON FUNCTION briofold_balance_point_add(uuid,text,text,timestamptz,bigint,bigint,text),
 briofold_balance_check(financial_receipt_observations),briofold_balance_warnings(uuid,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION briofold_balance_point_add(uuid,text,text,timestamptz,bigint,bigint,text),
 briofold_balance_warnings(uuid,text) TO ekmivo_finance_reader;
COMMIT;
