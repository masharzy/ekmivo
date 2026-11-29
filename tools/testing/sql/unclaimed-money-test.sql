-- Assertions for 0280 (after the full suite in one session: stub, production functions, 0272-0280 twice).
CREATE OR REPLACE FUNCTION pg_temp.ok(cond boolean,msg text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF cond IS NOT TRUE THEN RAISE EXCEPTION 'FAILED: %',msg; END IF; END $$;
CREATE OR REPLACE FUNCTION pg_temp.err(q text) RETURNS text LANGUAGE plpgsql AS $$
BEGIN EXECUTE q; RETURN 'none'; EXCEPTION WHEN others THEN RETURN SQLSTATE; END $$;
SELECT set_config('ekmivo.workspace_id','aaaaaaaa-0000-4000-8000-000000000001',false),set_config('ekmivo.environment','live',false);
-- A checkout that expired an hour ago, and its money arriving now on a5 from a payer with no checkout.
INSERT INTO payment_intents(id,merchant_reference,amount_minor,expires_at) VALUES(md5('unc-late')::uuid,'UNC-LATE',70000,now()-interval '1 hour');
INSERT INTO financial_receipt_observations(id,receiving_account_id,payer_hmac,amount_minor,direction,original_transaction_at)
 VALUES(md5('unc-obs')::uuid,'00000000-0000-4000-8000-0000000000a5',repeat('u',64),70000,'incoming',now());
INSERT INTO financial_receipt_observations(id,receiving_account_id,payer_hmac,amount_minor,direction,original_transaction_at)
 VALUES(md5('unc-old')::uuid,'00000000-0000-4000-8000-0000000000a5',repeat('u',64),70000,'incoming',now()-interval '40 days');
CREATE OR REPLACE FUNCTION pg_temp.listed(id uuid) RETURNS boolean LANGUAGE sql AS $$
 SELECT EXISTS(SELECT 1 FROM jsonb_array_elements(briofold_unclaimed_list('aaaaaaaa-0000-4000-8000-000000000001','live')->'items') x WHERE x->>'id'=id::text) $$;

SELECT pg_temp.ok(pg_temp.listed(md5('unc-obs')::uuid),'unclaimed money listed');
SELECT pg_temp.ok(NOT pg_temp.listed(md5('unc-old')::uuid),'older than 30 days not listed');
SELECT pg_temp.ok(NOT EXISTS(SELECT 1 FROM jsonb_array_elements(briofold_unclaimed_list('aaaaaaaa-0000-4000-8000-000000000001','live')->'items') x
 WHERE x ? 'payer_hmac' OR x ? 'provider_reference_hmac'),'no payer or TrxID data in the list');
SELECT pg_temp.ok(NOT EXISTS(SELECT 1 FROM jsonb_array_elements(briofold_unclaimed_list('aaaaaaaa-0000-4000-8000-000000000001','live')->'items') x
 JOIN financial_payments f ON f.observation_id=(x->>'id')::uuid),'paid SMS not listed');
-- Errors
SELECT pg_temp.ok(pg_temp.err($q$SELECT briofold_unclaimed_attach('aaaaaaaa-0000-4000-8000-000000000001','live',md5('unc-obs')::uuid,'NOPE')$q$)='P7204','unknown reference');
SELECT pg_temp.ok(pg_temp.err($q$SELECT briofold_unclaimed_attach('aaaaaaaa-0000-4000-8000-000000000001','live',md5('unc-obs')::uuid,'')$q$)='P7201','empty reference');
SELECT pg_temp.ok(pg_temp.err($q$SELECT briofold_unclaimed_attach('aaaaaaaa-0000-4000-8000-000000000001','live',md5('unc-obs')::uuid,'order')$q$)='P7201','several checkouts share the reference');
INSERT INTO payment_intents(id,merchant_reference,amount_minor,expires_at) VALUES(md5('unc-cancel')::uuid,'UNC-CANCEL',70000,now()+interval '1 hour');
INSERT INTO pg05_intent_events(workspace_id,environment,intent_id,event_type) VALUES('aaaaaaaa-0000-4000-8000-000000000001','live',md5('unc-cancel')::uuid,'cancelled');
SELECT pg_temp.ok(pg_temp.err($q$SELECT briofold_unclaimed_attach('aaaaaaaa-0000-4000-8000-000000000001','live',md5('unc-obs')::uuid,'UNC-CANCEL')$q$)='P7205','cancelled checkout refused');
SELECT pg_temp.ok(pg_temp.err($q$SELECT briofold_unclaimed_attach('aaaaaaaa-0000-4000-8000-000000000001','live',md5('unc-old')::uuid,'UNC-LATE')$q$)='none','older SMS can still be attached by hand');
DELETE FROM briofold_payment_proofs WHERE intent_id=md5('unc-late')::uuid;
DELETE FROM briofold_review_cases WHERE observation_id=md5('unc-old')::uuid;
-- Attach the late money to the expired checkout: paid, shop-confirmed, out of the list
SELECT briofold_unclaimed_attach('aaaaaaaa-0000-4000-8000-000000000001','live',md5('unc-obs')::uuid,' UNC-LATE ');
SELECT pg_temp.ok(pg05_intent_state('aaaaaaaa-0000-4000-8000-000000000001','live',md5('unc-late')::uuid)='completed','expired checkout paid by hand');
SELECT pg_temp.ok((SELECT state='approved' AND decision_reason='manual_attach' AND kind='exact' FROM briofold_review_cases WHERE observation_id=md5('unc-obs')::uuid),'recorded as manual attach');
SELECT pg_temp.ok(NOT EXISTS(SELECT 1 FROM financial_payments WHERE observation_id=md5('unc-obs')::uuid),'never an SMS-verified payment');
SELECT pg_temp.ok(NOT pg_temp.listed(md5('unc-obs')::uuid),'no longer unclaimed');
SELECT pg_temp.ok(pg_temp.err($q$SELECT briofold_unclaimed_attach('aaaaaaaa-0000-4000-8000-000000000001','live',md5('unc-obs')::uuid,'UNC-LATE')$q$)='P7205','cannot attach twice');
SELECT pg_temp.ok(has_function_privilege('ekmivo_finance_reader','briofold_unclaimed_attach(uuid,text,uuid,text)','EXECUTE'),'grant');
SELECT 'unclaimed money 0280: all checks passed' AS result;
