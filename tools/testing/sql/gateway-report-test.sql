-- Assertions for 0292 (after the full suite in one session; API payments and receipts from earlier tests exist).
CREATE OR REPLACE FUNCTION pg_temp.ok(cond boolean,msg text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF cond IS NOT TRUE THEN RAISE EXCEPTION 'FAILED: %',msg; END IF; END $$;
CREATE OR REPLACE FUNCTION pg_temp.err(q text) RETURNS text LANGUAGE plpgsql AS $$
BEGIN EXECUTE q; RETURN 'none'; EXCEPTION WHEN others THEN RETURN SQLSTATE; END $$;
SELECT set_config('ekmivo.workspace_id','aaaaaaaa-0000-4000-8000-000000000001',false),set_config('ekmivo.environment','live',false);
CREATE TEMP TABLE rp AS SELECT briofold_gateway_report('aaaaaaaa-0000-4000-8000-000000000001','live',now()-interval '1 day',now()+interval '1 day') j;
SELECT pg_temp.ok((SELECT j IS NOT NULL AND jsonb_typeof(j->'sms')='array' AND jsonb_typeof(j->'api')='array' FROM rp),'report shape');
SELECT pg_temp.ok((SELECT sum((x->>'payment_count')::int) FROM rp,jsonb_array_elements(j->'api') x)=
 (SELECT count(*) FROM briofold_api_payments WHERE workspace_id='aaaaaaaa-0000-4000-8000-000000000001' AND environment='live' AND state='completed'),'every completed API payment counted once');
SELECT pg_temp.ok((SELECT (x->>'amount_minor')::bigint=100000 AND (x->>'provider_amount')::bigint=817 AND x->>'currency'='USD'
 FROM rp,jsonb_array_elements(j->'api') x WHERE x->>'provider'='stripe_api'),'Stripe: Taka and USD totals');
SELECT pg_temp.ok((SELECT x->'provider_amount'='null' FROM rp,jsonb_array_elements(j->'api') x WHERE x->>'provider'='bkash_api'),'Taka provider has no USD total');
SELECT pg_temp.ok((SELECT (j->'receipts'->>'payment_count')::int=(SELECT count(*) FROM briofold_payment_proofs WHERE workspace_id='aaaaaaaa-0000-4000-8000-000000000001'
 AND environment='live' AND state='approved' AND COALESCE(decision_reason,'') NOT LIKE 'api\_%') FROM rp),'receipt-confirmed counted, API not double counted');
SELECT pg_temp.ok((SELECT jsonb_array_length(briofold_gateway_report('aaaaaaaa-0000-4000-8000-000000000001','live',now()+interval '1 day',now()+interval '2 days')->'api')=0),'empty range');
SELECT pg_temp.ok(pg_temp.err($q$SELECT briofold_gateway_report('aaaaaaaa-0000-4000-8000-000000000001','live',now(),now()-interval '1 day')$q$)='P7201','backwards range refused');
SELECT pg_temp.ok(pg_temp.err($q$SELECT briofold_gateway_report('aaaaaaaa-0000-4000-8000-000000000001','live',now()-interval '400 days',now())$q$)='P7201','over a year refused');
SELECT pg_temp.ok(briofold_gateway_report('aaaaaaaa-0000-4000-8000-000000000001','sandbox',now()-interval '1 day',now()) IS NULL,'other realm sees nothing');
SELECT pg_temp.ok((SELECT COALESCE(sum((x->>'payment_count')::int),0) FROM rp,jsonb_array_elements(j->'sms') x)+(SELECT (j->'sms_without_gateway'->>'payment_count')::int FROM rp)
 =(SELECT count(*) FROM financial_payments WHERE workspace_id='aaaaaaaa-0000-4000-8000-000000000001' AND environment='live'),'every SMS payment counted once (with or without a gateway)');
SELECT 'gateway report 0292: all checks passed' AS result;
