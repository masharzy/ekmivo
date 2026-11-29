-- Assertions for 0285 (after the full suite in one session: stub, production functions, 0272-0285 twice).
CREATE OR REPLACE FUNCTION pg_temp.ok(cond boolean,msg text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF cond IS NOT TRUE THEN RAISE EXCEPTION 'FAILED: %',msg; END IF; END $$;
CREATE OR REPLACE FUNCTION pg_temp.err(q text) RETURNS text LANGUAGE plpgsql AS $$
BEGIN EXECUTE q; RETURN 'none'; EXCEPTION WHEN others THEN RETURN SQLSTATE; END $$;
SELECT set_config('ekmivo.workspace_id','aaaaaaaa-0000-4000-8000-000000000001',false),set_config('ekmivo.environment','live',false);
CREATE TEMP TABLE ag AS SELECT briofold_gateway_save('aaaaaaaa-0000-4000-8000-000000000001','live',NULL,'{"provider":"bkash_api","type":"api"}',NULL) j;
SELECT pg_temp.ok((SELECT j->>'kind'='api' AND j->'api'='null' FROM ag),'API gateway, no credentials yet');
INSERT INTO payment_intents(id,merchant_reference,amount_minor,expires_at) VALUES(md5('api-int')::uuid,'API-1',100000,now()+interval '1 hour');
INSERT INTO pg05_checkout_tokens VALUES(md5('api-tok')||md5('api-tok2'),'aaaaaaaa-0000-4000-8000-000000000001','live',md5('api-int')::uuid);
SELECT pg_temp.ok(jsonb_array_length(briofold_checkout_gateways(md5('api-tok')||md5('api-tok2'))->'apis')=0,'not offered without credentials');
SELECT pg_temp.ok(pg_temp.err(format($q$SELECT briofold_gateway_api_set('aaaaaaaa-0000-4000-8000-000000000001','live',%L,'\x01'::bytea,true)$q$,(SELECT j->>'id' FROM ag)))='P7201','too short to be sealed');
SELECT pg_temp.ok(pg_temp.err($q$SELECT briofold_gateway_api_set('aaaaaaaa-0000-4000-8000-000000000001','live',(SELECT gateway_id FROM briofold_gateway_accounts LIMIT 1),decode(repeat('ab',40),'hex'),true)$q$)='P7201','wallet gateway has no API credentials');
UPDATE ag SET j=briofold_gateway_api_set('aaaaaaaa-0000-4000-8000-000000000001','live',(j->>'id')::uuid,decode(repeat('ab',40),'hex'),true);
SELECT pg_temp.ok((SELECT (j->'api'->>'configured')::boolean AND (j->'api'->>'sandbox')::boolean AND NOT j::text LIKE '%abab%' FROM ag),'configured, sealed bytes never in JSON');
SELECT pg_temp.ok((SELECT x->'lines'->>'payable_minor'='100000' FROM jsonb_array_elements(briofold_checkout_gateways(md5('api-tok')||md5('api-tok2'))->'apis') x),'offered on checkout');
SELECT pg_temp.ok((briofold_api_checkout(md5('api-tok')||md5('api-tok2'),(SELECT (j->>'id')::uuid FROM ag))->>'payable_minor')='100000','API server gets what it needs');
-- Start: amount must be what the checkout asks
SELECT pg_temp.ok(pg_temp.err(format($q$SELECT briofold_api_payment_start(%L,%L,'TR0011A',99999)$q$,md5('api-tok')||md5('api-tok2'),(SELECT j->>'id' FROM ag)))='P7205','wrong amount refused');
SELECT briofold_api_payment_start(md5('api-tok')||md5('api-tok2'),(SELECT (j->>'id')::uuid FROM ag),'TR0011A',100000);
-- Finish: failed / less money -> nothing; completed exact -> paid; twice -> same answer
SELECT briofold_api_payment_start(md5('api-tok')||md5('api-tok2'),(SELECT (j->>'id')::uuid FROM ag),'TR0011B',100000);
SELECT pg_temp.ok(briofold_api_payment_finish('bkash_api','TR0011B','Completed',99000,NULL)->>'result'='failed','less money is not a payment');
SELECT pg_temp.ok(pg05_intent_state('aaaaaaaa-0000-4000-8000-000000000001','live',md5('api-int')::uuid)<>'completed','not paid yet');
SELECT pg_temp.ok(briofold_api_payment_finish('bkash_api','TR0011A','Completed',100000,repeat('e',64))->>'result'='completed','completed');
SELECT pg_temp.ok(pg05_intent_state('aaaaaaaa-0000-4000-8000-000000000001','live',md5('api-int')::uuid)='completed','checkout paid');
SELECT pg_temp.ok((SELECT decision_reason FROM briofold_payment_proofs WHERE intent_id=md5('api-int')::uuid)='api_bkash_api','recorded as API payment');
SELECT pg_temp.ok(briofold_api_payment_finish('bkash_api','TR0011A','Completed',100000,repeat('e',64))->>'result'='completed','idempotent');
SELECT pg_temp.ok(pg_temp.err($q$SELECT briofold_api_payment_finish('bkash_api','NOPE','Completed',1,NULL)$q$)='P7204','unknown payment');
SELECT pg_temp.ok(jsonb_array_length(briofold_checkout_gateways(md5('api-tok')||md5('api-tok2'))->'apis')=0,'paid checkout offers no API');
SELECT 'api gateway 0285: all checks passed' AS result;
-- 0286 Nagad API
CREATE TEMP TABLE ng AS SELECT briofold_gateway_save('aaaaaaaa-0000-4000-8000-000000000001','live',NULL,'{"provider":"nagad_api","type":"api"}',NULL) j;
SELECT pg_temp.ok(briofold_gateway_api_provider('aaaaaaaa-0000-4000-8000-000000000001','live',(SELECT (j->>'id')::uuid FROM ng))='nagad_api','provider lookup');
SELECT pg_temp.ok(briofold_gateway_api_provider('aaaaaaaa-0000-4000-8000-000000000001','live',(SELECT gateway_id FROM briofold_gateway_accounts LIMIT 1)) IS NULL,'wallet gateway is not an API gateway');
SELECT pg_temp.ok(briofold_gateway_api_provider('aaaaaaaa-0000-4000-8000-000000000001','sandbox',(SELECT (j->>'id')::uuid FROM ng)) IS NULL,'other realm sees nothing');
INSERT INTO payment_intents(id,merchant_reference,amount_minor,expires_at) VALUES(md5('ng-int')::uuid,'NG-1',50000,now()+interval '1 hour');
INSERT INTO pg05_checkout_tokens VALUES(md5('ng-tok')||md5('ng-tok2'),'aaaaaaaa-0000-4000-8000-000000000001','live',md5('ng-int')::uuid);
UPDATE ng SET j=briofold_gateway_api_set('aaaaaaaa-0000-4000-8000-000000000001','live',(j->>'id')::uuid,decode(repeat('cd',60),'hex'),false);
SELECT pg_temp.ok((SELECT count(*) FROM jsonb_array_elements(briofold_checkout_gateways(md5('ng-tok')||md5('ng-tok2'))->'apis') x WHERE x->>'provider'='nagad_api')=1,'Nagad offered');
SELECT briofold_api_payment_start(md5('ng-tok')||md5('ng-tok2'),(SELECT (j->>'id')::uuid FROM ng),'NGREF0001',50000);
SELECT pg_temp.ok(briofold_api_payment_finish('nagad_api','NGREF0001','Completed',50000,NULL)->>'result'='completed','Nagad completed');
SELECT pg_temp.ok(pg05_intent_state('aaaaaaaa-0000-4000-8000-000000000001','live',md5('ng-int')::uuid)='completed','Nagad checkout paid');
SELECT 'nagad api 0286: all checks passed' AS result;
-- 0287 SSLCommerz
CREATE TEMP TABLE sc AS SELECT briofold_gateway_save('aaaaaaaa-0000-4000-8000-000000000001','live',NULL,'{"provider":"sslcommerz_api","type":"api"}',NULL) j;
SELECT pg_temp.ok(briofold_gateway_api_provider('aaaaaaaa-0000-4000-8000-000000000001','live',(SELECT (j->>'id')::uuid FROM sc))='sslcommerz_api','SSLCommerz is an API gateway');
INSERT INTO payment_intents(id,merchant_reference,amount_minor,expires_at) VALUES(md5('sc-int')::uuid,'SC-1',75000,now()+interval '1 hour');
INSERT INTO pg05_checkout_tokens VALUES(md5('sc-tok')||md5('sc-tok2'),'aaaaaaaa-0000-4000-8000-000000000001','live',md5('sc-int')::uuid);
UPDATE sc SET j=briofold_gateway_api_set('aaaaaaaa-0000-4000-8000-000000000001','live',(j->>'id')::uuid,decode(repeat('ef',50),'hex'),true);
SELECT briofold_api_payment_start(md5('sc-tok')||md5('sc-tok2'),(SELECT (j->>'id')::uuid FROM sc),'BF0123456789abcdef01',75000);
SELECT pg_temp.ok(briofold_api_payment_finish('sslcommerz_api','BF0123456789abcdef01','Failed',75000,NULL)->>'result'='failed','declined card is not a payment');
SELECT pg_temp.ok(pg05_intent_state('aaaaaaaa-0000-4000-8000-000000000001','live',md5('sc-int')::uuid)<>'completed','still open after a decline');
SELECT briofold_api_payment_start(md5('sc-tok')||md5('sc-tok2'),(SELECT (j->>'id')::uuid FROM sc),'BF0123456789abcdef02',75000);
SELECT pg_temp.ok(briofold_api_payment_finish('sslcommerz_api','BF0123456789abcdef02','Completed',75000,repeat('a',64))->>'result'='completed','second try paid');
SELECT pg_temp.ok(pg05_intent_state('aaaaaaaa-0000-4000-8000-000000000001','live',md5('sc-int')::uuid)='completed','SSLCommerz checkout paid');
SELECT 'sslcommerz 0287: all checks passed' AS result;
-- 0288 PayStation
CREATE TEMP TABLE ps AS SELECT briofold_gateway_save('aaaaaaaa-0000-4000-8000-000000000001','live',NULL,'{"provider":"paystation_api","type":"api"}',NULL) j;
SELECT pg_temp.ok(briofold_gateway_api_provider('aaaaaaaa-0000-4000-8000-000000000001','live',(SELECT (j->>'id')::uuid FROM ps))='paystation_api','PayStation is an API gateway');
INSERT INTO payment_intents(id,merchant_reference,amount_minor,expires_at) VALUES(md5('ps-int')::uuid,'PS-1',120000,now()+interval '1 hour');
INSERT INTO pg05_checkout_tokens VALUES(md5('ps-tok')||md5('ps-tok2'),'aaaaaaaa-0000-4000-8000-000000000001','live',md5('ps-int')::uuid);
UPDATE ps SET j=briofold_gateway_api_set('aaaaaaaa-0000-4000-8000-000000000001','live',(j->>'id')::uuid,decode(repeat('ab',50),'hex'),true);
SELECT briofold_api_payment_start(md5('ps-tok')||md5('ps-tok2'),(SELECT (j->>'id')::uuid FROM ps),'BFaaaaaaaaaaaaaaaaaa',120000);
SELECT pg_temp.ok(briofold_api_payment_finish('paystation_api','BFaaaaaaaaaaaaaaaaaa','Completed',120000,NULL)->>'result'='completed','PayStation paid');
SELECT pg_temp.ok(pg05_intent_state('aaaaaaaa-0000-4000-8000-000000000001','live',md5('ps-int')::uuid)='completed','PayStation checkout paid');
SELECT 'paystation 0288: all checks passed' AS result;
