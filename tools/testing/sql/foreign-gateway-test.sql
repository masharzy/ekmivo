-- Assertions for 0289 (after the full suite in one session).
CREATE OR REPLACE FUNCTION pg_temp.ok(cond boolean,msg text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF cond IS NOT TRUE THEN RAISE EXCEPTION 'FAILED: %',msg; END IF; END $$;
CREATE OR REPLACE FUNCTION pg_temp.err(q text) RETURNS text LANGUAGE plpgsql AS $$
BEGIN EXECUTE q; RETURN 'none'; EXCEPTION WHEN others THEN RETURN SQLSTATE; END $$;
SELECT set_config('ekmivo.workspace_id','aaaaaaaa-0000-4000-8000-000000000001',false),set_config('ekmivo.environment','live',false);
SELECT pg_temp.ok(briofold_foreign_amount(100000,12250,2)=817,'1000 Tk at 122.50 = 8.17 USD (8.163 rounded up)');
SELECT pg_temp.ok(briofold_foreign_amount(100000,1200000000,8)=8334,'1000 Tk at 1.2 crore Tk/BTC = 8334 satoshi (rounded up)');
SELECT pg_temp.ok(briofold_foreign_amount(12250,12250,2)=100,'exact rate gives exact amount');
CREATE TEMP TABLE fg AS SELECT briofold_gateway_save('aaaaaaaa-0000-4000-8000-000000000001','live',NULL,'{"provider":"usdt","type":"personal"}',NULL) j;
SELECT pg_temp.ok((SELECT j->>'kind'='other' AND j->'foreign'='null' FROM fg),'foreign gateway, not set yet');
INSERT INTO payment_intents(id,merchant_reference,amount_minor,expires_at) VALUES(md5('fg-int')::uuid,'FG-1',100000,now()+interval '1 hour');
INSERT INTO pg05_checkout_tokens VALUES(md5('fg-tok')||md5('fg-tok2'),'aaaaaaaa-0000-4000-8000-000000000001','live',md5('fg-int')::uuid);
SELECT pg_temp.ok(jsonb_array_length(briofold_checkout_gateways(md5('fg-tok')||md5('fg-tok2'))->'foreign')=0,'not offered before the rate and address are set');
SELECT pg_temp.ok(pg_temp.err(format($q$SELECT briofold_gateway_foreign_set('aaaaaaaa-0000-4000-8000-000000000001','live',%L,'{"rate_minor":0,"account_id":"TXyz123"}')$q$,(SELECT j->>'id' FROM fg)))='P7201','rate 0 refused');
SELECT pg_temp.ok(pg_temp.err(format($q$SELECT briofold_gateway_foreign_set('aaaaaaaa-0000-4000-8000-000000000001','live',%L,'{"rate_minor":"12250","account_id":"TXyz123"}')$q$,(SELECT j->>'id' FROM fg)))='P7201','rate as text refused');
SELECT pg_temp.ok(pg_temp.err(format($q$SELECT briofold_gateway_foreign_set('aaaaaaaa-0000-4000-8000-000000000001','live',%L,'{"rate_minor":12250,"account_id":"TXyz123","extra":1}')$q$,(SELECT j->>'id' FROM fg)))='P7201','unknown field refused');
SELECT pg_temp.ok(pg_temp.err($q$SELECT briofold_gateway_foreign_set('aaaaaaaa-0000-4000-8000-000000000001','live',(SELECT gateway_id FROM briofold_gateway_accounts LIMIT 1),'{"rate_minor":12250,"account_id":"TXyz123"}')$q$)='P7201','wallet gateway has no rate');
UPDATE fg SET j=briofold_gateway_foreign_set('aaaaaaaa-0000-4000-8000-000000000001','live',(j->>'id')::uuid,'{"rate_minor":12250,"account_id":"TXyz1234567890","network":"TRC20","note":"Only TRC20"}');
SELECT pg_temp.ok((SELECT j->'foreign'->>'currency'='USD' AND (j->'foreign'->>'rate_minor')::bigint=12250 FROM fg),'set');
SELECT pg_temp.ok((SELECT x->>'foreign_minor'='817' AND x->>'currency'='USD' AND x->'account'->>'network'='TRC20' AND x->'lines'->>'payable_minor'='100000'
 FROM jsonb_array_elements(briofold_checkout_gateways(md5('fg-tok')||md5('fg-tok2'))->'foreign') x),'checkout shows 8.17 USD for 1000 Tk');
SELECT pg_temp.ok(briofold_gateway_api_provider('aaaaaaaa-0000-4000-8000-000000000001','live',(SELECT (j->>'id')::uuid FROM fg)) IS NULL,'not an API gateway');
SELECT 'foreign gateway 0289: all checks passed' AS result;
