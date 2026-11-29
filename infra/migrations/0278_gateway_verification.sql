-- 0278: Payment automation Phase 4, verification settings per gateway (flag BRIOFOLD_PAYMENT_GATEWAYS_ENABLED).
-- Apply to BOTH financial realms after 0277. Defaults keep today's behaviour exactly.
-- * Verification method: 'sender' (today: sender number + amount + time) or 'trx_id' (the customer must
--   give the TrxID; an SMS alone never completes such a checkout, 0277 matches it by TrxID).
-- * Payment window (minutes, empty = the checkout's own expiry): SMS accepted from the moment the customer
--   picks the number until then; the checkout shows expired after it. Never longer than the checkout.
-- * Pending: on (default) = mismatches go to the shop's Pending list; off = they do not (a TrxID that does
--   not fit is answered "did not match"). Auto-pending above (empty = off): a payment above this amount is
--   never completed automatically; it goes to Pending (needs Pending on).
-- * Pause hours (Asia/Dhaka, may cross midnight): the gateway is not offered and no number is given out.
-- The settings are copied onto each attempt when the customer picks a number, so changing a gateway later
-- does not change a checkout already in progress.
-- pg07_match and pg05_intent_state are edited in place (text replace, checked) so the production text
-- stays the base; briofold_underpaid_auto, review and TrxID functions are replaced. Safe to run twice.
BEGIN;
DO $$BEGIN
 IF to_regclass('public.briofold_proof_refs') IS NULL OR to_regprocedure('briofold_underpaid_auto(financial_receipt_observations)') IS NULL THEN
  RAISE EXCEPTION '0278 requires 0277'; END IF;
END $$;

ALTER TABLE briofold_gateways ADD COLUMN IF NOT EXISTS verify_method text NOT NULL DEFAULT 'sender';
ALTER TABLE briofold_gateways ADD COLUMN IF NOT EXISTS payment_window_minutes integer;
ALTER TABLE briofold_gateways ADD COLUMN IF NOT EXISTS pending_enabled boolean NOT NULL DEFAULT true;
ALTER TABLE briofold_gateways ADD COLUMN IF NOT EXISTS auto_pending_above_minor bigint;
ALTER TABLE briofold_gateways ADD COLUMN IF NOT EXISTS pause_enabled boolean NOT NULL DEFAULT false;
ALTER TABLE briofold_gateways ADD COLUMN IF NOT EXISTS pause_start time;
ALTER TABLE briofold_gateways ADD COLUMN IF NOT EXISTS pause_end time;
DO $$BEGIN
 IF NOT EXISTS(SELECT 1 FROM pg_constraint WHERE conname='briofold_gateways_verification_check') THEN
  ALTER TABLE briofold_gateways ADD CONSTRAINT briofold_gateways_verification_check CHECK(
   verify_method IN ('sender','trx_id')
   AND (payment_window_minutes IS NULL OR payment_window_minutes BETWEEN 1 AND 10080)
   AND (auto_pending_above_minor IS NULL OR (auto_pending_above_minor BETWEEN 1 AND 100000000000 AND pending_enabled))
   AND (NOT pause_enabled OR (pause_start IS NOT NULL AND pause_end IS NOT NULL AND pause_start<>pause_end)));
 END IF;
END $$;

ALTER TABLE payment_attempts ADD COLUMN IF NOT EXISTS verify_method text NOT NULL DEFAULT 'sender';
ALTER TABLE payment_attempts ADD COLUMN IF NOT EXISTS pending_enabled boolean NOT NULL DEFAULT true;
ALTER TABLE payment_attempts ADD COLUMN IF NOT EXISTS auto_pending_above_minor bigint;
DO $$BEGIN
 IF NOT EXISTS(SELECT 1 FROM pg_constraint WHERE conname='payment_attempts_verification_check') THEN
  ALTER TABLE payment_attempts ADD CONSTRAINT payment_attempts_verification_check CHECK(
   verify_method IN ('sender','trx_id') AND (auto_pending_above_minor IS NULL OR auto_pending_above_minor>0));
 END IF;
END $$;

ALTER TABLE briofold_review_cases DROP CONSTRAINT IF EXISTS briofold_review_cases_kind_check;
ALTER TABLE briofold_review_cases ADD CONSTRAINT briofold_review_cases_kind_check
 CHECK(kind IN ('underpaid','overpaid','ambiguous','exact','above_limit'));
ALTER TABLE briofold_proof_refs DROP CONSTRAINT IF EXISTS briofold_proof_refs_result_check;
ALTER TABLE briofold_proof_refs ADD CONSTRAINT briofold_proof_refs_result_check
 CHECK(result IN ('waiting','matched','pending_review','ambiguous','mismatch'));

-- Is the gateway inside its pause hours right now (Dhaka time)? A range may cross midnight.
CREATE OR REPLACE FUNCTION briofold_gateway_paused(g briofold_gateways,p_at timestamptz DEFAULT now()) RETURNS boolean
LANGUAGE sql STABLE SET search_path=public,pg_temp AS $$
 SELECT COALESCE(g.pause_enabled AND CASE
  WHEN g.pause_start<g.pause_end THEN (p_at AT TIME ZONE 'Asia/Dhaka')::time>=g.pause_start AND (p_at AT TIME ZONE 'Asia/Dhaka')::time<g.pause_end
  ELSE (p_at AT TIME ZONE 'Asia/Dhaka')::time>=g.pause_start OR (p_at AT TIME ZONE 'Asia/Dhaka')::time<g.pause_end END,false)
$$;

-- Copy the gateway's settings onto the attempt; refuse a number of a disabled or paused gateway.
CREATE OR REPLACE FUNCTION briofold_attempt_verification() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=public,pg_temp AS $$
DECLARE g briofold_gateways;
BEGIN
 SELECT gw.* INTO g FROM briofold_gateway_accounts m JOIN briofold_gateways gw ON gw.id=m.gateway_id
 WHERE m.account_id=NEW.receiving_account_id AND m.workspace_id=NEW.workspace_id AND m.environment=NEW.environment
  AND gw.deleted_at IS NULL;
 IF g.id IS NULL THEN RETURN NEW; END IF;
 IF g.status<>'active' OR briofold_gateway_paused(g,NEW.issued_at) THEN
  RAISE EXCEPTION 'receiving account unavailable' USING ERRCODE='23514';
 END IF;
 NEW.verify_method:=g.verify_method;
 NEW.pending_enabled:=g.pending_enabled;
 NEW.auto_pending_above_minor:=g.auto_pending_above_minor;
 IF g.payment_window_minutes IS NOT NULL THEN
  NEW.window_end:=LEAST(NEW.window_end,NEW.issued_at+make_interval(mins=>g.payment_window_minutes));
 END IF;
 RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS briofold_attempt_verification ON payment_attempts;
CREATE TRIGGER briofold_attempt_verification BEFORE INSERT ON payment_attempts
 FOR EACH ROW EXECUTE FUNCTION briofold_attempt_verification();

-- A checkout whose (shortened) payment window is over shows expired, like one past its expiry.
-- Only attempts with a window shorter than the checkout count, so older checkouts are unchanged.
CREATE OR REPLACE FUNCTION briofold_attempt_window_over(p_workspace uuid,p_environment text,p_intent uuid,p_expires timestamptz)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path=public,pg_temp AS $$
 SELECT EXISTS(SELECT 1 FROM payment_attempts w WHERE w.workspace_id=p_workspace AND w.environment=p_environment
   AND w.intent_id=p_intent AND w.window_end<p_expires)
  AND NOT EXISTS(SELECT 1 FROM payment_attempts w WHERE w.workspace_id=p_workspace AND w.environment=p_environment
   AND w.intent_id=p_intent AND w.window_end>now())
$$;

DO $$
DECLARE def text; n integer; old_expiry text:='WHEN i.expires_at<=now() THEN ''expired''';
 anchor text:=' SELECT i.id INTO locked_intent FROM payment_intents i';
 block text:=$b$ IF a.auto_pending_above_minor IS NOT NULL AND o.amount_minor>a.auto_pending_above_minor THEN
  -- 0278 verification: above the shop's auto-pending amount, never automatic.
  UPDATE pg07_receipt_results SET status='unmatched',reason='auto_pending_above_limit',
   processed_at=now() WHERE observation_id=o_id;
  INSERT INTO briofold_review_cases(workspace_id,environment,observation_id,kind,suggested_intent_id,
   received_amount_minor,expected_amount_minor)
  VALUES(o.workspace_id,o.environment,o.id,'above_limit',a.intent_id,o.amount_minor,a.amount_minor)
  ON CONFLICT(observation_id) DO NOTHING;
  RETURN 'unmatched';
 END IF;
$b$;
BEGIN
 def:=pg_get_functiondef('pg07_match(uuid,bigint)'::regprocedure);
 IF position('auto_pending_above_limit' IN def)=0 THEN
  n:=(length(def)-length(replace(def,'p.method=o.method','')))/length('p.method=o.method');
  IF position('0275 tolerance' IN def)=0 OR n<>5 OR (length(def)-length(replace(def,anchor,'')))/length(anchor)<>1 THEN
   RAISE EXCEPTION '0278: pg07_match is not the expected 0275 version'; END IF;
  def:=replace(def,'p.method=o.method','p.method=o.method AND p.verify_method=''sender''');
  def:=replace(def,anchor,block||anchor);
  EXECUTE def;
 END IF;
 def:=pg_get_functiondef('pg05_intent_state(uuid,text,uuid)'::regprocedure);
 IF position('briofold_attempt_window_over' IN def)=0 THEN
  IF (length(def)-length(replace(def,old_expiry,'')))/length(old_expiry)<>1 THEN
   RAISE EXCEPTION '0278: pg05_intent_state is not the expected version'; END IF;
  def:=replace(def,old_expiry,'WHEN i.expires_at<=now() OR briofold_attempt_window_over(i.workspace_id,i.environment,i.id,i.expires_at) THEN ''expired''');
  EXECUTE def;
 END IF;
END $$;

-- 0275 underpaid-within-tolerance confirmation, now only for sender-verified attempts and never above
-- the auto-pending amount (those stay in Pending).
CREATE OR REPLACE FUNCTION briofold_underpaid_auto(o financial_receipt_observations) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path=public,pg_temp AS $$
DECLARE a payment_attempts; n integer;
BEGIN
 SELECT count(*) INTO n FROM payment_attempts p
 WHERE p.workspace_id=o.workspace_id AND p.environment=o.environment
  AND p.receiving_account_id=o.receiving_account_id AND p.payer_hmac=o.payer_hmac
  AND p.method=o.method AND p.verify_method='sender' AND p.currency=o.currency
  AND p.amount_minor>o.amount_minor AND o.amount_minor>=p.amount_minor-p.under_tolerance_minor
  AND o.original_transaction_at>=briofold_sms_window_start(p.window_start,o.time_precision)
  AND o.original_transaction_at<p.window_end;
 IF n<>1 THEN RETURN false; END IF;
 SELECT p.* INTO a FROM payment_attempts p
 WHERE p.workspace_id=o.workspace_id AND p.environment=o.environment
  AND p.receiving_account_id=o.receiving_account_id AND p.payer_hmac=o.payer_hmac
  AND p.method=o.method AND p.verify_method='sender' AND p.currency=o.currency
  AND p.amount_minor>o.amount_minor AND o.amount_minor>=p.amount_minor-p.under_tolerance_minor
  AND o.original_transaction_at>=briofold_sms_window_start(p.window_start,o.time_precision)
  AND o.original_transaction_at<p.window_end;
 IF a.auto_pending_above_minor IS NOT NULL AND o.amount_minor>a.auto_pending_above_minor THEN RETURN false; END IF;
 PERFORM 1 FROM payment_intents i WHERE i.workspace_id=a.workspace_id AND i.environment=a.environment
  AND i.id=a.intent_id AND i.expires_at>now() FOR UPDATE SKIP LOCKED;
 IF NOT FOUND OR pg05_intent_state(a.workspace_id,a.environment,a.intent_id) IN ('completed','cancelled','expired')
  OR EXISTS(SELECT 1 FROM briofold_payment_proofs WHERE workspace_id=a.workspace_id AND environment=a.environment
   AND intent_id=a.intent_id AND state IN ('approved','auto_verified'))
  OR EXISTS(SELECT 1 FROM briofold_review_cases WHERE observation_id=o.id) THEN
  RETURN false;
 END IF;
 INSERT INTO briofold_payment_proofs(workspace_id,environment,intent_id,state,decided_at,decision_reason,seen_at)
 VALUES(a.workspace_id,a.environment,a.intent_id,'approved',now(),'sms_underpaid_tolerance',now())
 ON CONFLICT(workspace_id,environment,intent_id) DO UPDATE SET state='approved',decided_at=now(),
  decision_reason='sms_underpaid_tolerance',seen_at=COALESCE(briofold_payment_proofs.seen_at,now()),updated_at=now();
 INSERT INTO briofold_review_cases(workspace_id,environment,observation_id,kind,suggested_intent_id,received_amount_minor,
  expected_amount_minor,state,decided_intent_id,decision_reason,decided_at)
 VALUES(o.workspace_id,o.environment,o.id,'underpaid',a.intent_id,o.amount_minor,a.amount_minor,'approved',a.intent_id,
  'auto_underpaid_tolerance',now());
 RETURN true;
END $$;

-- Pending list (0274): only sender-verified attempts whose gateway keeps Pending on.
CREATE OR REPLACE FUNCTION briofold_review_candidates(o financial_receipt_observations,p_exact boolean)
RETURNS SETOF payment_attempts LANGUAGE sql STABLE SECURITY DEFINER SET search_path=public,pg_temp AS $$
 SELECT p.* FROM payment_attempts p
 WHERE p.workspace_id=o.workspace_id AND p.environment=o.environment
  AND p.receiving_account_id=o.receiving_account_id AND p.payer_hmac=o.payer_hmac
  AND p.method=o.method AND p.verify_method='sender' AND p.pending_enabled AND p.currency=o.currency
  AND (p.amount_minor=o.amount_minor)=p_exact
  AND o.original_transaction_at>=briofold_sms_window_start(p.window_start,o.time_precision)
  AND o.original_transaction_at<p.window_end
  AND pg05_intent_state(p.workspace_id,p.environment,p.intent_id)<>'completed'
$$;
CREATE OR REPLACE FUNCTION briofold_review_sync(p_workspace uuid,p_environment text) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=public,pg_temp AS $$
DECLARE r record; o financial_receipt_observations; n integer:=0; c integer; first payment_attempts;
BEGIN
 FOR r IN SELECT rr.observation_id,rr.reason FROM pg07_receipt_results rr
  WHERE rr.workspace_id=p_workspace AND rr.environment=p_environment
   AND rr.reason IN ('partial_amount_requires_reconciliation','excess_amount_requires_reconciliation','multiple_exact_candidates')
   AND NOT EXISTS(SELECT 1 FROM briofold_review_cases k WHERE k.observation_id=rr.observation_id)
  ORDER BY rr.processed_at NULLS LAST LIMIT 500
 LOOP
  SELECT * INTO o FROM financial_receipt_observations WHERE id=r.observation_id
   AND workspace_id=p_workspace AND environment=p_environment;
  CONTINUE WHEN o.id IS NULL OR o.amount_minor IS NULL OR o.amount_minor<=0;
  SELECT count(*) INTO c FROM briofold_review_candidates(o,r.reason='multiple_exact_candidates');
  -- 0278: no candidate left means every fitting checkout has Pending switched off.
  CONTINUE WHEN c=0;
  SELECT * INTO first FROM briofold_review_candidates(o,r.reason='multiple_exact_candidates') x
   ORDER BY x.issued_at DESC LIMIT 1;
  INSERT INTO briofold_review_cases(workspace_id,environment,observation_id,kind,suggested_intent_id,
   received_amount_minor,expected_amount_minor)
  VALUES(p_workspace,p_environment,o.id,
   CASE WHEN r.reason='multiple_exact_candidates' OR c<>1 THEN 'ambiguous'
        WHEN first.amount_minor>o.amount_minor THEN 'underpaid' ELSE 'overpaid' END,
   CASE WHEN c=1 THEN first.intent_id END,o.amount_minor,CASE WHEN c=1 THEN first.amount_minor END)
  ON CONFLICT(observation_id) DO NOTHING;
  GET DIAGNOSTICS c=ROW_COUNT; n:=n+c;
 END LOOP;
 RETURN n;
END $$;

-- TrxID matching (0277) with auto-pending and the Pending switch.
CREATE OR REPLACE FUNCTION briofold_proof_trx_check(p_workspace uuid,p_environment text,p_intent uuid) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path=public,pg_temp AS $$
DECLARE r briofold_proof_refs; o financial_receipt_observations; a payment_attempts; n integer; st text; kind text;
BEGIN
 SELECT * INTO r FROM briofold_proof_refs WHERE workspace_id=p_workspace AND environment=p_environment
  AND intent_id=p_intent FOR UPDATE;
 IF r.intent_id IS NULL THEN RETURN NULL; END IF;
 IF r.result IN ('matched','pending_review','mismatch') THEN RETURN r.result; END IF;
 st:=pg05_intent_state(p_workspace,p_environment,p_intent);
 IF st IN ('completed','cancelled') THEN RETURN r.result; END IF;
 -- Unused SMS with one of the TrxIDs, on a number this checkout offered, same provider.
 SELECT count(DISTINCT x.id) INTO n FROM financial_receipt_observations x
 JOIN payment_attempts p ON p.workspace_id=x.workspace_id AND p.environment=x.environment
  AND p.intent_id=p_intent AND p.receiving_account_id=x.receiving_account_id AND p.method=x.method
 WHERE x.workspace_id=p_workspace AND x.environment=p_environment AND x.direction='incoming'
  AND x.amount_minor>0 AND x.provider_reference_hmac=ANY(r.refs)
  AND NOT EXISTS(SELECT 1 FROM financial_payments f WHERE f.workspace_id=x.workspace_id AND f.environment=x.environment AND f.observation_id=x.id)
  AND NOT EXISTS(SELECT 1 FROM briofold_review_cases k WHERE k.observation_id=x.id AND k.state IN ('open','approved'));
 IF n=0 THEN
  UPDATE briofold_proof_refs SET checked_at=now() WHERE workspace_id=p_workspace AND environment=p_environment AND intent_id=p_intent;
  RETURN 'waiting';
 END IF;
 IF n>1 THEN
  UPDATE briofold_proof_refs SET result='ambiguous',checked_at=now() WHERE workspace_id=p_workspace AND environment=p_environment AND intent_id=p_intent;
  RETURN 'ambiguous';
 END IF;
 SELECT x.* INTO o FROM financial_receipt_observations x
 JOIN payment_attempts p ON p.workspace_id=x.workspace_id AND p.environment=x.environment
  AND p.intent_id=p_intent AND p.receiving_account_id=x.receiving_account_id AND p.method=x.method
 WHERE x.workspace_id=p_workspace AND x.environment=p_environment AND x.direction='incoming'
  AND x.amount_minor>0 AND x.provider_reference_hmac=ANY(r.refs)
  AND NOT EXISTS(SELECT 1 FROM financial_payments f WHERE f.workspace_id=x.workspace_id AND f.environment=x.environment AND f.observation_id=x.id)
  AND NOT EXISTS(SELECT 1 FROM briofold_review_cases k WHERE k.observation_id=x.id AND k.state IN ('open','approved'))
 LIMIT 1 FOR UPDATE OF x;
 -- The attempt on that number (latest if the checkout offered it twice) gives the tolerance.
 SELECT p.* INTO a FROM payment_attempts p WHERE p.workspace_id=p_workspace AND p.environment=p_environment
  AND p.intent_id=p_intent AND p.receiving_account_id=o.receiving_account_id AND p.method=o.method
 ORDER BY p.issued_at DESC LIMIT 1;
 PERFORM 1 FROM payment_intents WHERE workspace_id=p_workspace AND environment=p_environment AND id=p_intent FOR UPDATE;
 kind:=CASE WHEN o.amount_minor=a.amount_minor THEN 'exact'
  WHEN o.amount_minor>a.amount_minor THEN 'overpaid' ELSE 'underpaid' END;
 -- Automatic only when the SMS sender is the number the customer gave at checkout: a TrxID
 -- copied from someone else's screenshot must not pay a stranger's order by itself.
 IF o.payer_hmac=a.payer_hmac AND o.amount_minor>=a.amount_minor-a.under_tolerance_minor
  AND (a.over_tolerance_minor IS NULL OR o.amount_minor<=a.amount_minor+a.over_tolerance_minor)
  AND (a.auto_pending_above_minor IS NULL OR o.amount_minor<=a.auto_pending_above_minor) THEN
  IF EXISTS(SELECT 1 FROM briofold_payment_proofs WHERE workspace_id=p_workspace AND environment=p_environment
    AND intent_id=p_intent AND state IN ('approved','auto_verified')) THEN RETURN r.result; END IF;
  INSERT INTO briofold_payment_proofs(workspace_id,environment,intent_id,state,decided_at,decision_reason,seen_at)
  VALUES(p_workspace,p_environment,p_intent,'approved',now(),'trx_id_match',now())
  ON CONFLICT(workspace_id,environment,intent_id) DO UPDATE SET state='approved',decided_at=now(),
   decision_reason='trx_id_match',seen_at=COALESCE(briofold_payment_proofs.seen_at,now()),updated_at=now();
  INSERT INTO briofold_review_cases(workspace_id,environment,observation_id,kind,source,suggested_intent_id,received_amount_minor,
   expected_amount_minor,state,decided_intent_id,decision_reason,decided_at)
  VALUES(p_workspace,p_environment,o.id,kind,'trx_id',p_intent,o.amount_minor,a.amount_minor,'approved',p_intent,'trx_id_match',now())
  ON CONFLICT(observation_id) DO UPDATE SET kind=EXCLUDED.kind,source='trx_id',suggested_intent_id=EXCLUDED.suggested_intent_id,
   expected_amount_minor=EXCLUDED.expected_amount_minor,state='approved',decided_intent_id=EXCLUDED.decided_intent_id,
   decision_reason='trx_id_match',decided_at=now()
  WHERE briofold_review_cases.state='rejected';
  UPDATE briofold_proof_refs SET result='matched',checked_at=now() WHERE workspace_id=p_workspace AND environment=p_environment AND intent_id=p_intent;
  RETURN 'matched';
 END IF;
 -- 0278: everything fits but the amount is above the shop's auto-pending limit -> Pending.
 IF o.payer_hmac=a.payer_hmac AND o.amount_minor>=a.amount_minor-a.under_tolerance_minor
  AND (a.over_tolerance_minor IS NULL OR o.amount_minor<=a.amount_minor+a.over_tolerance_minor) THEN
  kind:='above_limit';
 ELSIF NOT a.pending_enabled THEN
  -- Pending switched off for this gateway: the customer is told it did not match.
  UPDATE briofold_proof_refs SET result='mismatch',checked_at=now() WHERE workspace_id=p_workspace AND environment=p_environment AND intent_id=p_intent;
  RETURN 'mismatch';
 END IF;
 INSERT INTO briofold_review_cases(workspace_id,environment,observation_id,kind,source,suggested_intent_id,received_amount_minor,expected_amount_minor)
 VALUES(p_workspace,p_environment,o.id,kind,'trx_id',p_intent,o.amount_minor,a.amount_minor)
 ON CONFLICT(observation_id) DO UPDATE SET kind=EXCLUDED.kind,source='trx_id',suggested_intent_id=EXCLUDED.suggested_intent_id,
  expected_amount_minor=EXCLUDED.expected_amount_minor,state='open',decided_intent_id=NULL,decision_reason=NULL,decided_at=NULL
 WHERE briofold_review_cases.state='rejected';
 UPDATE briofold_proof_refs SET result='pending_review',checked_at=now() WHERE workspace_id=p_workspace AND environment=p_environment AND intent_id=p_intent;
 RETURN 'pending_review';
END $$;
REVOKE ALL ON FUNCTION briofold_proof_trx_check(uuid,text,uuid),briofold_proof_trx_recheck(uuid,text),
 briofold_proof_trx(text,text[]) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION briofold_proof_trx(text,text[]) TO ekmivo_finance_reader;
COMMIT;


CREATE OR REPLACE FUNCTION briofold_proof_trx(p_digest text,p_refs text[]) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=public,pg_temp AS $$
DECLARE t pg05_checkout_tokens; res text;
BEGIN
 t:=briofold_proof_checkout(p_digest);
 IF t.intent_id IS NULL THEN RETURN NULL; END IF;
 IF p_refs IS NOT NULL THEN
  IF cardinality(p_refs) NOT BETWEEN 1 AND 12 OR EXISTS(SELECT 1 FROM unnest(p_refs) x WHERE x !~ '^[a-f0-9]{64}$') THEN
   RAISE EXCEPTION 'invalid trx refs' USING ERRCODE='22023'; END IF;
  INSERT INTO briofold_proof_refs(workspace_id,environment,intent_id,refs)
  VALUES(t.workspace_id,t.environment,t.intent_id,p_refs)
  ON CONFLICT(workspace_id,environment,intent_id) DO UPDATE SET refs=EXCLUDED.refs,result='waiting',checked_at=NULL
  WHERE briofold_proof_refs.result IN ('waiting','ambiguous','mismatch');
 END IF;
 res:=briofold_proof_trx_check(t.workspace_id,t.environment,t.intent_id);
 RETURN jsonb_build_object('trx_result',res,'state',pg05_intent_state(t.workspace_id,t.environment,t.intent_id));
END $$;


CREATE OR REPLACE FUNCTION briofold_gateway_json(g briofold_gateways) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=public,pg_temp AS $$
 SELECT jsonb_build_object('id',g.id,'provider',g.provider,'provider_name',p.name,'logo',p.logo,
  'type',g.gateway_type,'label',g.label,'display_name',g.display_name,
  'min_amount_minor',g.min_amount_minor,'max_amount_minor',g.max_amount_minor,
  'fixed_discount_minor',g.fixed_discount_minor,'percent_discount_bp',g.percent_discount_bp,
  'fixed_charge_minor',g.fixed_charge_minor,'percent_charge_bp',g.percent_charge_bp,
  'underpaid_tolerance_minor',g.underpaid_tolerance_minor,'overpaid_tolerance_minor',g.overpaid_tolerance_minor,
  'verify_method',g.verify_method,'payment_window_minutes',g.payment_window_minutes,
  'pending_enabled',g.pending_enabled,'auto_pending_above_minor',g.auto_pending_above_minor,
  'pause_enabled',g.pause_enabled,'pause_start',to_char(g.pause_start,'HH24:MI'),'pause_end',to_char(g.pause_end,'HH24:MI'),
  'paused_now',briofold_gateway_paused(g),
  'has_qr',g.qr_object_key IS NOT NULL,'status',g.status,'position',g.position,
  'version',g.version,'created_at',g.created_at,'updated_at',g.updated_at,
  'account_count',(SELECT count(*) FROM briofold_gateway_accounts m
    JOIN pg06_account_configuration c ON c.account_id=m.account_id AND c.deleted_at IS NULL
    WHERE m.gateway_id=g.id))
 FROM briofold_providers p WHERE p.code=g.provider
$$;

-- Save the verification settings. Every field is sent each time; an absent field takes its default
-- (sender, no window, Pending on, no auto-pending, no pause). Times are "HH:MM" Dhaka time.
CREATE OR REPLACE FUNCTION briofold_gateway_set_verification(g uuid,p_body jsonb) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path=public,pg_temp AS $$
BEGIN
 IF (p_body ? 'pending_enabled' AND jsonb_typeof(p_body->'pending_enabled') NOT IN ('boolean','null'))
  OR (p_body ? 'pause_enabled' AND jsonb_typeof(p_body->'pause_enabled') NOT IN ('boolean','null'))
  OR (p_body->>'pause_start' IS NOT NULL AND p_body->>'pause_start' !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$')
  OR (p_body->>'pause_end' IS NOT NULL AND p_body->>'pause_end' !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$') THEN
  RAISE EXCEPTION 'invalid gateway' USING ERRCODE='P7201'; END IF;
 BEGIN
  UPDATE briofold_gateways SET
   verify_method=COALESCE(p_body->>'verify_method','sender'),
   payment_window_minutes=(p_body->>'payment_window_minutes')::integer,
   pending_enabled=COALESCE((p_body->>'pending_enabled')::boolean,true),
   auto_pending_above_minor=(p_body->>'auto_pending_above_minor')::bigint,
   pause_enabled=COALESCE((p_body->>'pause_enabled')::boolean,false),
   pause_start=(p_body->>'pause_start')::time,
   pause_end=(p_body->>'pause_end')::time
  WHERE id=g;
 EXCEPTION WHEN check_violation OR invalid_text_representation OR numeric_value_out_of_range OR invalid_datetime_format THEN
  RAISE EXCEPTION 'invalid gateway' USING ERRCODE='P7201';
 END;
END $$;

CREATE OR REPLACE FUNCTION briofold_gateway_save(p_workspace uuid,p_environment text,p_id uuid,p_body jsonb,p_version bigint)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=public,pg_temp AS $$
DECLARE pr briofold_providers; g briofold_gateways; v_type text; v_min bigint; v_max bigint;
BEGIN
 IF NOT briofold_gateway_scope(p_workspace,p_environment) THEN RETURN NULL; END IF;
 IF jsonb_typeof(p_body)<>'object' OR EXISTS(SELECT 1 FROM jsonb_object_keys(p_body) k WHERE k NOT IN
   ('provider','type','label','display_name','min_amount_minor','max_amount_minor','fixed_discount_minor',
    'percent_discount_bp','fixed_charge_minor','percent_charge_bp','status',
    'underpaid_tolerance_minor','overpaid_tolerance_minor','verify_method','payment_window_minutes',
    'pending_enabled','auto_pending_above_minor','pause_enabled','pause_start','pause_end')) THEN
  RAISE EXCEPTION 'invalid gateway' USING ERRCODE='P7201'; END IF;
 BEGIN
  v_min:=(p_body->>'min_amount_minor')::bigint; v_max:=(p_body->>'max_amount_minor')::bigint;
 EXCEPTION WHEN others THEN RAISE EXCEPTION 'invalid gateway' USING ERRCODE='P7201'; END;
 IF p_id IS NULL THEN
  SELECT * INTO pr FROM briofold_providers WHERE code=p_body->>'provider' AND enabled;
  v_type:=p_body->>'type';
  IF pr.code IS NULL OR v_type IS NULL OR NOT v_type=ANY(pr.types) THEN
   RAISE EXCEPTION 'invalid gateway' USING ERRCODE='P7201'; END IF;
 ELSE
  SELECT * INTO g FROM briofold_gateways WHERE id=p_id AND workspace_id=p_workspace
   AND environment=p_environment AND deleted_at IS NULL FOR UPDATE;
  IF g.id IS NULL THEN RAISE EXCEPTION 'gateway not found' USING ERRCODE='P7204'; END IF;
  IF p_version IS DISTINCT FROM g.version THEN RAISE EXCEPTION 'stale gateway' USING ERRCODE='P7202'; END IF;
  IF (p_body ? 'provider' AND p_body->>'provider'<>g.provider) OR (p_body ? 'type' AND p_body->>'type'<>g.gateway_type) THEN
   RAISE EXCEPTION 'invalid gateway' USING ERRCODE='P7201'; END IF;
 END IF;
 BEGIN
  IF p_id IS NULL THEN
   INSERT INTO briofold_gateways(workspace_id,environment,provider,gateway_type,label,display_name,
    min_amount_minor,max_amount_minor,fixed_discount_minor,percent_discount_bp,fixed_charge_minor,percent_charge_bp,status,position)
   VALUES(p_workspace,p_environment,pr.code,v_type,COALESCE(p_body->>'label',''),
    COALESCE(NULLIF(btrim(p_body->>'display_name'),''),pr.name),v_min,v_max,
    COALESCE((p_body->>'fixed_discount_minor')::bigint,0),COALESCE((p_body->>'percent_discount_bp')::integer,0),
    COALESCE((p_body->>'fixed_charge_minor')::bigint,0),COALESCE((p_body->>'percent_charge_bp')::integer,0),
    COALESCE(p_body->>'status','active'),
    COALESCE((SELECT max(position)+1 FROM briofold_gateways WHERE workspace_id=p_workspace
      AND environment=p_environment AND deleted_at IS NULL),0))
   RETURNING * INTO g;
  ELSE
   UPDATE briofold_gateways SET label=COALESCE(p_body->>'label',''),
    display_name=COALESCE(NULLIF(btrim(p_body->>'display_name'),''),display_name),
    min_amount_minor=v_min,max_amount_minor=v_max,
    fixed_discount_minor=COALESCE((p_body->>'fixed_discount_minor')::bigint,0),
    percent_discount_bp=COALESCE((p_body->>'percent_discount_bp')::integer,0),
    fixed_charge_minor=COALESCE((p_body->>'fixed_charge_minor')::bigint,0),
    percent_charge_bp=COALESCE((p_body->>'percent_charge_bp')::integer,0),
    status=COALESCE(p_body->>'status',status),version=version+1,updated_at=now()
   WHERE id=g.id RETURNING * INTO g;
  END IF;
 EXCEPTION WHEN check_violation OR invalid_text_representation OR numeric_value_out_of_range OR not_null_violation THEN
  RAISE EXCEPTION 'invalid gateway' USING ERRCODE='P7201';
 END;
 PERFORM briofold_gateway_set_tolerance(g.id,p_body,p_id IS NULL);
 PERFORM briofold_gateway_set_verification(g.id,p_body);
 SELECT * INTO g FROM briofold_gateways WHERE id=g.id;
 RETURN briofold_gateway_json(g);
END $$;

CREATE OR REPLACE FUNCTION briofold_gateway_quote(p_workspace uuid,p_environment text,p_id uuid,p_amount bigint) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=public,pg_temp AS $$
DECLARE g briofold_gateways; q jsonb; why text:=NULL;
BEGIN
 IF NOT briofold_gateway_scope(p_workspace,p_environment) THEN RETURN NULL; END IF;
 IF p_amount IS NULL OR p_amount<1 OR p_amount>100000000000 THEN RAISE EXCEPTION 'invalid gateway' USING ERRCODE='P7201'; END IF;
 SELECT * INTO g FROM briofold_gateways WHERE id=p_id AND workspace_id=p_workspace
  AND environment=p_environment AND deleted_at IS NULL;
 IF g.id IS NULL THEN RAISE EXCEPTION 'gateway not found' USING ERRCODE='P7204'; END IF;
 q:=briofold_gateway_payable(p_amount,g.fixed_discount_minor,g.percent_discount_bp,g.fixed_charge_minor,g.percent_charge_bp);
 IF g.status<>'active' THEN why:='DISABLED';
 ELSIF briofold_gateway_paused(g) THEN why:='PAUSED';
 ELSIF g.min_amount_minor IS NOT NULL AND p_amount<g.min_amount_minor THEN why:='BELOW_MINIMUM';
 ELSIF g.max_amount_minor IS NOT NULL AND p_amount>g.max_amount_minor THEN why:='ABOVE_MAXIMUM';
 ELSIF (q->>'payable_minor')::bigint<1 THEN why:='PAYABLE_NOT_POSITIVE';
 END IF;
 RETURN q||jsonb_build_object('gateway_id',g.id,'offered',why IS NULL,'reason',why);
END $$;

REVOKE ALL ON FUNCTION briofold_gateway_paused(briofold_gateways,timestamptz),briofold_attempt_verification(),
 briofold_attempt_window_over(uuid,text,uuid,timestamptz),briofold_gateway_set_verification(uuid,jsonb),
 briofold_underpaid_auto(financial_receipt_observations),briofold_review_candidates(financial_receipt_observations,boolean),
 briofold_review_sync(uuid,text),briofold_proof_trx_check(uuid,text,uuid),briofold_gateway_json(briofold_gateways) FROM PUBLIC;
REVOKE ALL ON FUNCTION briofold_proof_trx(text,text[]),briofold_gateway_save(uuid,text,uuid,jsonb,bigint),
 briofold_gateway_quote(uuid,text,uuid,bigint) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION briofold_proof_trx(text,text[]),briofold_gateway_save(uuid,text,uuid,jsonb,bigint),
 briofold_gateway_quote(uuid,text,uuid,bigint) TO ekmivo_finance_reader;
COMMIT;
