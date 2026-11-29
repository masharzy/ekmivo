-- 0280: Payment automation Phase 6b, unclaimed money (flag BRIOFOLD_PAYMENT_GATEWAYS_ENABLED).
-- Apply to BOTH financial realms after 0279. Owner rule (2026-11-26): money that came in after a checkout
-- expired, or that fits no checkout, goes to an "unclaimed" list and the shop attaches it to an order by hand.
-- * briofold_unclaimed_list: incoming SMS with an amount from the last 30 days that paid nothing and is not
--   held by a Pending case. Suffix, provider, amount, time only (no phone numbers, no TrxID).
-- * briofold_unclaimed_attach: the shop attaches one to a checkout by its order reference. Recorded the same
--   way as accepting a Pending case (shop-confirmed, 0271/0274): a review case decided 'manual_attach' plus an
--   approved proof. Never an SMS-verified payment. Refused for paid or cancelled checkouts; an expired
--   checkout is allowed (the usual case: money sent late). Safe to run twice.
BEGIN;
DO $$BEGIN
 IF to_regprocedure('briofold_review_approve(uuid,text,uuid,uuid)') IS NULL OR to_regclass('public.briofold_proof_refs') IS NULL THEN
  RAISE EXCEPTION '0280 requires 0274 and 0277'; END IF;
END $$;

CREATE OR REPLACE FUNCTION briofold_unclaimed_list(p_workspace uuid,p_environment text) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=public,pg_temp AS $$
BEGIN
 IF NOT briofold_gateway_scope(p_workspace,p_environment) THEN RETURN NULL; END IF;
 RETURN jsonb_build_object('items',COALESCE((SELECT jsonb_agg(jsonb_build_object('id',o.id,'method',o.method,
   'amount_minor',o.amount_minor,'received_at',COALESCE(o.original_transaction_at,o.created_at),'account_suffix',a.display_suffix,
   'reason',r.reason) ORDER BY COALESCE(o.original_transaction_at,o.created_at) DESC)
  FROM (SELECT * FROM financial_receipt_observations x WHERE x.workspace_id=p_workspace AND x.environment=p_environment
    AND x.direction='incoming' AND x.amount_minor>0 AND COALESCE(x.original_transaction_at,x.created_at)>now()-interval '30 days'
    AND NOT EXISTS(SELECT 1 FROM financial_payments f WHERE f.workspace_id=x.workspace_id AND f.environment=x.environment AND f.observation_id=x.id)
    AND NOT EXISTS(SELECT 1 FROM briofold_review_cases k WHERE k.observation_id=x.id AND k.state IN ('open','approved'))
    ORDER BY COALESCE(x.original_transaction_at,x.created_at) DESC LIMIT 300) o
  LEFT JOIN financial_receiving_accounts a ON a.id=o.receiving_account_id
  LEFT JOIN pg07_receipt_results r ON r.observation_id=o.id),'[]'::jsonb));
END $$;

CREATE OR REPLACE FUNCTION briofold_unclaimed_attach(p_workspace uuid,p_environment text,p_observation uuid,p_reference text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=public,pg_temp AS $$
DECLARE o financial_receipt_observations; i payment_intents; n integer; st text; k briofold_review_cases; res jsonb;
BEGIN
 IF NOT briofold_gateway_scope(p_workspace,p_environment) THEN RETURN NULL; END IF;
 IF p_reference IS NULL OR length(btrim(p_reference)) NOT BETWEEN 1 AND 128 THEN RAISE EXCEPTION 'invalid review' USING ERRCODE='P7201'; END IF;
 SELECT * INTO o FROM financial_receipt_observations WHERE id=p_observation AND workspace_id=p_workspace
  AND environment=p_environment AND direction='incoming' AND amount_minor>0 FOR UPDATE;
 IF o.id IS NULL THEN RAISE EXCEPTION 'review not found' USING ERRCODE='P7204'; END IF;
 IF EXISTS(SELECT 1 FROM financial_payments f WHERE f.workspace_id=o.workspace_id AND f.environment=o.environment AND f.observation_id=o.id)
  OR EXISTS(SELECT 1 FROM briofold_review_cases WHERE observation_id=o.id AND state IN ('open','approved')) THEN
  RAISE EXCEPTION 'review decided' USING ERRCODE='P7205'; END IF;
 SELECT count(*) INTO n FROM payment_intents WHERE workspace_id=p_workspace AND environment=p_environment AND merchant_reference=btrim(p_reference);
 IF n=0 THEN RAISE EXCEPTION 'checkout not found' USING ERRCODE='P7204'; END IF;
 IF n>1 THEN RAISE EXCEPTION 'several checkouts' USING ERRCODE='P7201'; END IF;
 SELECT * INTO i FROM payment_intents WHERE workspace_id=p_workspace AND environment=p_environment AND merchant_reference=btrim(p_reference) FOR UPDATE;
 st:=pg05_intent_state(p_workspace,p_environment,i.id);
 IF st IN ('completed','cancelled') THEN RAISE EXCEPTION 'checkout already paid' USING ERRCODE='P7205'; END IF;
 INSERT INTO briofold_review_cases(workspace_id,environment,observation_id,kind,suggested_intent_id,received_amount_minor,expected_amount_minor)
 VALUES(p_workspace,p_environment,o.id,CASE WHEN o.amount_minor=i.amount_minor THEN 'exact' WHEN o.amount_minor>i.amount_minor THEN 'overpaid' ELSE 'underpaid' END,
  i.id,o.amount_minor,i.amount_minor)
 ON CONFLICT(observation_id) DO UPDATE SET kind=EXCLUDED.kind,source='sms',suggested_intent_id=EXCLUDED.suggested_intent_id,
  expected_amount_minor=EXCLUDED.expected_amount_minor,state='open',decided_intent_id=NULL,decision_reason=NULL,decided_at=NULL
 WHERE briofold_review_cases.state='rejected'
 RETURNING * INTO k;
 IF k.id IS NULL THEN RAISE EXCEPTION 'review decided' USING ERRCODE='P7205'; END IF;
 res:=briofold_review_approve(p_workspace,p_environment,k.id,i.id);
 UPDATE briofold_review_cases SET decision_reason='manual_attach' WHERE id=k.id;
 RETURN res||jsonb_build_object('decision_reason','manual_attach');
END $$;

REVOKE ALL ON FUNCTION briofold_unclaimed_list(uuid,text),briofold_unclaimed_attach(uuid,text,uuid,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION briofold_unclaimed_list(uuid,text),briofold_unclaimed_attach(uuid,text,uuid,text) TO ekmivo_finance_reader;
COMMIT;
