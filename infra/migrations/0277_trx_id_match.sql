-- Financial databases (sandbox and live). Payment automation Phase 3c, owner
-- decision 2026-11-26: when the customer gives a Transaction ID, the shop's SMS
-- with that TrxID is used whenever it arrived (no time window), like PipraPay.
--
-- The SMS TrxID is stored only as an HMAC (provider_reference_hmac, key in the
-- API), so the API sends the HMACs of the customer's TrxID (each provider, as
-- typed and upper-case) and they are kept in briofold_proof_refs. The database
-- then checks now and again whenever the shop's Pending list or the customer's
-- checkout status is read, so an SMS that arrives later is still found.
--
-- A TrxID SMS counts only if: incoming, same shop, arrived on a number this
-- checkout offered (one of its attempts), same provider, and not already used
-- by a payment or claimed by another Pending case. Then:
--  * sender = the number the customer gave AND amount within the attempt's
--    tolerance -> checkout paid as "confirmed" (0271 path, decision_reason
--    trx_id_match), SMS claimed by an approved case;
--  * otherwise (other sender, or amount outside tolerance) -> one Pending case;
--  * two different SMS with these TrxIDs -> nothing automatic (shop decides).
-- Never an SMS-verified payment (that requires the time window), never on a paid
-- or cancelled checkout. Nothing runs while BRIOFOLD_PAYMENT_GATEWAYS_ENABLED is off.
-- Safe to run twice.
BEGIN;
DO $$BEGIN
 IF to_regclass('public.briofold_review_cases') IS NULL OR to_regprocedure('briofold_proof_checkout(text)') IS NULL
  OR NOT EXISTS(SELECT 1 FROM information_schema.columns WHERE table_name='payment_attempts' AND column_name='over_tolerance_minor') THEN
  RAISE EXCEPTION '0277 requires 0265, 0274 and 0275';
 END IF;
END $$;

ALTER TABLE briofold_review_cases ADD COLUMN IF NOT EXISTS source text NOT NULL DEFAULT 'sms';
ALTER TABLE briofold_review_cases DROP CONSTRAINT IF EXISTS briofold_review_cases_kind_check;
ALTER TABLE briofold_review_cases ADD CONSTRAINT briofold_review_cases_kind_check
 CHECK(kind IN ('underpaid','overpaid','ambiguous','exact'));
DO $$BEGIN
 IF NOT EXISTS(SELECT 1 FROM pg_constraint WHERE conname='briofold_review_cases_source_check') THEN
  ALTER TABLE briofold_review_cases ADD CONSTRAINT briofold_review_cases_source_check CHECK(source IN ('sms','trx_id'));
 END IF;
END $$;

CREATE TABLE IF NOT EXISTS briofold_proof_refs(
 workspace_id uuid NOT NULL,
 environment text NOT NULL CHECK(environment IN ('sandbox','live')),
 intent_id uuid NOT NULL,
 refs text[] NOT NULL CHECK(cardinality(refs) BETWEEN 1 AND 12),
 result text NOT NULL DEFAULT 'waiting' CHECK(result IN ('waiting','matched','pending_review','ambiguous')),
 checked_at timestamptz,
 created_at timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(workspace_id,environment,intent_id),
 FOREIGN KEY(workspace_id,environment,intent_id) REFERENCES payment_intents(workspace_id,environment,id)
);

-- One check of one checkout. Returns the result now stored in briofold_proof_refs.
CREATE OR REPLACE FUNCTION briofold_proof_trx_check(p_workspace uuid,p_environment text,p_intent uuid) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path=public,pg_temp AS $$
DECLARE r briofold_proof_refs; o financial_receipt_observations; a payment_attempts; n integer; st text; kind text;
BEGIN
 SELECT * INTO r FROM briofold_proof_refs WHERE workspace_id=p_workspace AND environment=p_environment
  AND intent_id=p_intent FOR UPDATE;
 IF r.intent_id IS NULL THEN RETURN NULL; END IF;
 IF r.result IN ('matched','pending_review') THEN RETURN r.result; END IF;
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
  AND (a.over_tolerance_minor IS NULL OR o.amount_minor<=a.amount_minor+a.over_tolerance_minor) THEN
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
 INSERT INTO briofold_review_cases(workspace_id,environment,observation_id,kind,source,suggested_intent_id,received_amount_minor,expected_amount_minor)
 VALUES(p_workspace,p_environment,o.id,kind,'trx_id',p_intent,o.amount_minor,a.amount_minor)
 ON CONFLICT(observation_id) DO UPDATE SET kind=EXCLUDED.kind,source='trx_id',suggested_intent_id=EXCLUDED.suggested_intent_id,
  expected_amount_minor=EXCLUDED.expected_amount_minor,state='open',decided_intent_id=NULL,decision_reason=NULL,decided_at=NULL
 WHERE briofold_review_cases.state='rejected';
 UPDATE briofold_proof_refs SET result='pending_review',checked_at=now() WHERE workspace_id=p_workspace AND environment=p_environment AND intent_id=p_intent;
 RETURN 'pending_review';
END $$;

-- Check every waiting TrxID of the shop (called when the shop's Pending list is read).
CREATE OR REPLACE FUNCTION briofold_proof_trx_recheck(p_workspace uuid,p_environment text) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=public,pg_temp AS $$
DECLARE r record; n integer:=0;
BEGIN
 FOR r IN SELECT intent_id FROM briofold_proof_refs WHERE workspace_id=p_workspace AND environment=p_environment
  AND result='waiting' AND created_at>now()-interval '30 days' ORDER BY created_at LIMIT 200
 LOOP
  IF briofold_proof_trx_check(p_workspace,p_environment,r.intent_id) IN ('matched','pending_review') THEN n:=n+1; END IF;
 END LOOP;
 RETURN n;
END $$;

-- Public: the customer's checkout stores the HMACs of the TrxID it just submitted and checks at once.
-- Also used without p_refs (NULL) to re-check while the customer waits.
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
  WHERE briofold_proof_refs.result IN ('waiting','ambiguous');
 END IF;
 res:=briofold_proof_trx_check(t.workspace_id,t.environment,t.intent_id);
 RETURN jsonb_build_object('trx_result',res,'state',pg05_intent_state(t.workspace_id,t.environment,t.intent_id));
END $$;

-- 0274's Pending list, now re-checking waiting TrxIDs first.
CREATE OR REPLACE FUNCTION briofold_review_list(p_workspace uuid,p_environment text,p_state text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=public,pg_temp AS $$
BEGIN
 IF NOT briofold_gateway_scope(p_workspace,p_environment) THEN RETURN NULL; END IF;
 IF p_state IS NULL OR p_state NOT IN ('open','approved','rejected') THEN RAISE EXCEPTION 'invalid review' USING ERRCODE='P7201'; END IF;
 PERFORM briofold_proof_trx_recheck(p_workspace,p_environment);
 PERFORM briofold_review_sync(p_workspace,p_environment);
 RETURN jsonb_build_object('items',COALESCE((SELECT jsonb_agg(briofold_review_json(k)||jsonb_build_object('source',k.source) ORDER BY k.created_at DESC)
  FROM (SELECT * FROM briofold_review_cases WHERE workspace_id=p_workspace AND environment=p_environment AND state=p_state
   ORDER BY created_at DESC LIMIT 200) k),'[]'::jsonb));
END $$;

REVOKE ALL ON TABLE briofold_proof_refs FROM PUBLIC;
REVOKE ALL ON FUNCTION briofold_proof_trx_check(uuid,text,uuid),briofold_proof_trx_recheck(uuid,text),
 briofold_proof_trx(text,text[]) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION briofold_proof_trx(text,text[]) TO ekmivo_finance_reader;
COMMIT;
