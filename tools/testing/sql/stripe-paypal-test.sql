-- Assertions for 0290 (after the full suite in one session).
CREATE OR REPLACE FUNCTION pg_temp.ok(cond boolean,msg text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF cond IS NOT TRUE THEN RAISE EXCEPTION 'FAILED: %',msg; END IF; END $$;
CREATE OR REPLACE FUNCTION pg_temp.err(q text) RETURNS text LANGUAGE plpgsql AS $$
BEGIN EXECUTE q; RETURN 'none'; EXCEPTION WHEN others THEN RETURN SQLSTATE; END $$;
SELECT set_config('ekmivo.workspace_id','aaaaaaaa-0000-4000-8000-000000000001',false),set_config('ekmivo.environment','live',false);
CREATE TEMP TABLE sg AS SELECT briofold_gateway_save('aaaaaaaa-0000-4000-8000-000000000001','live',NULL,'{"provider":"stripe_api","type":"api"}',NULL) j;
INSERT INTO payment_intents(id,merchant_reference,amount_minor,expires_at) VALUES(md5('st-int')::uuid,'ST-1',100000,now()+interval '1 hour');
INSERT INTO pg05_checkout_tokens VALUES(md5('st-tok')||md5('st-tok2'),'aaaaaaaa-0000-4000-8000-000000000001','live',md5('st-int')::uuid);
UPDATE sg SET j=briofold_gateway_api_set('aaaaaaaa-0000-4000-8000-000000000001','live',(j->>'id')::uuid,decode(repeat('ab',50),'hex'),true);
SELECT pg_temp.ok((SELECT count(*) FROM jsonb_array_elements(briofold_checkout_gateways(md5('st-tok')||md5('st-tok2'))->'apis') x WHERE x->>'provider'='stripe_api')=0,'no rate, not offered');
SELECT pg_temp.ok(pg_temp.err(format($q$SELECT briofold_gateway_api_rate_set('aaaaaaaa-0000-4000-8000-000000000001','live',%L,0)$q$,(SELECT j->>'id' FROM sg)))='P7201','rate 0 refused');
SELECT pg_temp.ok(pg_temp.err($q$SELECT briofold_gateway_api_rate_set('aaaaaaaa-0000-4000-8000-000000000001','live',(SELECT id FROM briofold_gateways WHERE provider='bkash_api' LIMIT 1),12250)$q$)='P7201','Taka API has no rate');
UPDATE sg SET j=briofold_gateway_api_rate_set('aaaaaaaa-0000-4000-8000-000000000001','live',(j->>'id')::uuid,12250);
SELECT pg_temp.ok((SELECT j->'api'->>'currency'='USD' AND (j->'api'->>'rate_minor')::bigint=12250 AND (j->'api'->>'configured')::boolean FROM sg),'rate shown');
SELECT pg_temp.ok((SELECT x->>'currency'='USD' AND x->>'provider_amount'='817' FROM jsonb_array_elements(briofold_checkout_gateways(md5('st-tok')||md5('st-tok2'))->'apis') x WHERE x->>'provider'='stripe_api'),'8.17 USD offered');
SELECT pg_temp.ok((briofold_api_checkout(md5('st-tok')||md5('st-tok2'),(SELECT (j->>'id')::uuid FROM sg))->>'provider_amount')='817','API server gets the USD amount');
SELECT briofold_api_payment_start(md5('st-tok')||md5('st-tok2'),(SELECT (j->>'id')::uuid FROM sg),'cs_test_one',100000);
SELECT briofold_api_payment_start(md5('st-tok')||md5('st-tok2'),(SELECT (j->>'id')::uuid FROM sg),'cs_test_two',100000);
SELECT pg_temp.ok(briofold_api_payment_finish('stripe_api','cs_test_one','Completed',100000,NULL)->>'result'='failed','Taka-form answer for a USD payment refused');
SELECT pg_temp.ok(briofold_api_payment_finish('stripe_api','cs_test_two','Completed',817,'EUR',NULL)->>'result'='failed','wrong currency refused');
SELECT pg_temp.ok(pg05_intent_state('aaaaaaaa-0000-4000-8000-000000000001','live',md5('st-int')::uuid)<>'completed','still open');
SELECT briofold_api_payment_start(md5('st-tok')||md5('st-tok2'),(SELECT (j->>'id')::uuid FROM sg),'cs_test_three',100000);
SELECT pg_temp.ok(briofold_api_payment_finish('stripe_api','cs_test_three','Completed',816,'USD',NULL)->>'result'='failed','one cent less refused');
SELECT briofold_api_payment_start(md5('st-tok')||md5('st-tok2'),(SELECT (j->>'id')::uuid FROM sg),'cs_test_four',100000);
SELECT pg_temp.ok(briofold_api_payment_finish('stripe_api','cs_test_four','Completed',817,'USD',NULL)->>'result'='completed','exact USD paid');
SELECT pg_temp.ok(pg05_intent_state('aaaaaaaa-0000-4000-8000-000000000001','live',md5('st-int')::uuid)='completed','checkout paid');
SELECT pg_temp.ok((SELECT amount_minor=100000 AND currency='USD' AND provider_amount=817 FROM briofold_api_payments WHERE provider_payment_id='cs_test_four'),'Taka and USD both recorded');
SELECT 'stripe paypal 0290: all checks passed' AS result;
-- 0291 Cryptomus
CREATE TEMP TABLE cm AS SELECT briofold_gateway_save('aaaaaaaa-0000-4000-8000-000000000001','live',NULL,'{"provider":"cryptomus_api","type":"api"}',NULL) j;
INSERT INTO payment_intents(id,merchant_reference,amount_minor,expires_at) VALUES(md5('cm-int')::uuid,'CM-1',50000,now()+interval '1 hour');
INSERT INTO pg05_checkout_tokens VALUES(md5('cm-tok')||md5('cm-tok2'),'aaaaaaaa-0000-4000-8000-000000000001','live',md5('cm-int')::uuid);
UPDATE cm SET j=briofold_gateway_api_set('aaaaaaaa-0000-4000-8000-000000000001','live',(j->>'id')::uuid,decode(repeat('cd',50),'hex'),false);
UPDATE cm SET j=briofold_gateway_api_rate_set('aaaaaaaa-0000-4000-8000-000000000001','live',(j->>'id')::uuid,12000);
SELECT pg_temp.ok((SELECT x->>'provider_amount'='417' AND x->>'currency'='USD' FROM jsonb_array_elements(briofold_checkout_gateways(md5('cm-tok')||md5('cm-tok2'))->'apis') x WHERE x->>'provider'='cryptomus_api'),'500 Tk at 120 = 4.17 USD (rounded up)');
SELECT briofold_api_payment_start(md5('cm-tok')||md5('cm-tok2'),(SELECT (j->>'id')::uuid FROM cm),'BFcccccccccccccccccc',50000);
SELECT pg_temp.ok(briofold_api_payment_finish('cryptomus_api','BFcccccccccccccccccc','Completed',417,'USD',repeat('b',64))->>'result'='completed','Cryptomus paid');
SELECT pg_temp.ok(pg05_intent_state('aaaaaaaa-0000-4000-8000-000000000001','live',md5('cm-int')::uuid)='completed','Cryptomus checkout paid');
SELECT 'cryptomus 0291: all checks passed' AS result;
