-- Assertions for 0293 (after the full suite in one session).
CREATE OR REPLACE FUNCTION pg_temp.ok(cond boolean,msg text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF cond IS NOT TRUE THEN RAISE EXCEPTION 'FAILED: %',msg; END IF; END $$;
CREATE OR REPLACE FUNCTION pg_temp.err(q text) RETURNS text LANGUAGE plpgsql AS $$
BEGIN EXECUTE q; RETURN 'none'; EXCEPTION WHEN others THEN RETURN SQLSTATE; END $$;
SELECT set_config('ekmivo.workspace_id','aaaaaaaa-0000-4000-8000-000000000001',false),set_config('ekmivo.environment','live',false);
INSERT INTO pg08_endpoints(id,workspace_id,environment,active,url) VALUES
 (md5('ep-old')::uuid,'aaaaaaaa-0000-4000-8000-000000000001','live',true,'https://old.example/hook?token=secret'),
 (md5('ep-new')::uuid,'aaaaaaaa-0000-4000-8000-000000000001','live',true,'https://new.example/briofold'),
 (md5('ep-off')::uuid,'aaaaaaaa-0000-4000-8000-000000000001','live',false,'https://off.example/x');
SELECT pg_temp.ok((SELECT bool_and(NOT (x->>'confirmed_events')::boolean) AND NOT bool_or(x::text LIKE '%secret%') FROM jsonb_array_elements(briofold_webhook_endpoints('aaaaaaaa-0000-4000-8000-000000000001','live')) x),'off by default, host only');
SELECT briofold_webhook_confirmed_set('aaaaaaaa-0000-4000-8000-000000000001','live',md5('ep-new')::uuid,true);
SELECT briofold_webhook_confirmed_set('aaaaaaaa-0000-4000-8000-000000000001','live',md5('ep-off')::uuid,true);
SELECT pg_temp.ok(pg_temp.err($q$SELECT briofold_webhook_confirmed_set('aaaaaaaa-0000-4000-8000-000000000001','live',md5('nope')::uuid,true)$q$)='P7204','unknown endpoint');
SELECT pg_temp.ok(briofold_webhook_endpoints('aaaaaaaa-0000-4000-8000-000000000001','sandbox') IS NULL,'other realm sees nothing');
-- An API payment (0285 path) on a fresh checkout
CREATE TEMP TABLE wg AS SELECT id FROM briofold_gateways WHERE provider='bkash_api' AND workspace_id='aaaaaaaa-0000-4000-8000-000000000001' LIMIT 1;
INSERT INTO payment_intents(id,merchant_reference,amount_minor,expires_at) VALUES(md5('wh-int')::uuid,'WH-1',100000,now()+interval '1 hour');
INSERT INTO pg05_checkout_tokens VALUES(md5('wh-tok')||md5('wh-tok2'),'aaaaaaaa-0000-4000-8000-000000000001','live',md5('wh-int')::uuid);
SELECT briofold_api_payment_start(md5('wh-tok')||md5('wh-tok2'),(SELECT id FROM wg),'TRWH0001',100000);
SELECT briofold_api_payment_finish('bkash_api','TRWH0001','Completed',100000,NULL);
SELECT pg_temp.ok((SELECT count(*) FROM pg07_events WHERE event_type='payment.confirmed' AND payload->'data'->>'payment_intent_id'=md5('wh-int')::uuid::text)=1,'one confirmed event');
SELECT pg_temp.ok((SELECT payload->'data'->>'confirmation'='provider_api' AND payload->'data'->>'provider'='bkash_api' AND (payload->'data'->>'amount_minor')::bigint=100000
 AND payload->'data'->>'merchant_reference'='WH-1' FROM pg07_events WHERE event_type='payment.confirmed' AND payload->'data'->>'payment_intent_id'=md5('wh-int')::uuid::text),'payload');
SELECT pg_temp.ok((SELECT array_agg(d.endpoint_id) FROM pg08_deliveries d JOIN pg07_events e ON e.id=d.event_id WHERE e.payload->'data'->>'payment_intent_id'=md5('wh-int')::uuid::text)
 =ARRAY[md5('ep-new')::uuid],'only the opted-in active endpoint gets it');
-- The same checkout approved again (e.g. a proof update) does not send twice
UPDATE briofold_payment_proofs SET state='approved',updated_at=now() WHERE intent_id=md5('wh-int')::uuid;
SELECT pg_temp.ok((SELECT count(*) FROM pg07_events WHERE event_type='payment.confirmed' AND payload->'data'->>'payment_intent_id'=md5('wh-int')::uuid::text)=1,'once per checkout');
-- Receipt confirmed by the shop
INSERT INTO payment_intents(id,merchant_reference,amount_minor,expires_at) VALUES(md5('wh-int2')::uuid,'WH-2',30000,now()+interval '1 hour');
INSERT INTO briofold_payment_proofs(workspace_id,environment,intent_id,state,decided_at,decision_reason,seen_at)
 VALUES('aaaaaaaa-0000-4000-8000-000000000001','live',md5('wh-int2')::uuid,'approved',now(),NULL,now());
SELECT pg_temp.ok((SELECT payload->'data'->>'confirmation'='shop_receipt' AND payload->'data'->'provider'='null' FROM pg07_events WHERE event_type='payment.confirmed'
 AND payload->'data'->>'payment_intent_id'=md5('wh-int2')::uuid::text),'receipt confirmation event');
SELECT pg_temp.ok(NOT EXISTS(SELECT 1 FROM pg07_events WHERE event_type='payment.confirmed' AND payload->'data'->>'payment_intent_id' IS NULL),'every event names its checkout');
SELECT 'confirmed webhook 0293: all checks passed' AS result;
