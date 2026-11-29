-- Assertions for 0281 (after the full suite in one session: stub, production functions, 0272-0281 twice).
CREATE OR REPLACE FUNCTION pg_temp.ok(cond boolean,msg text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF cond IS NOT TRUE THEN RAISE EXCEPTION 'FAILED: %',msg; END IF; END $$;
CREATE OR REPLACE FUNCTION pg_temp.err(q text) RETURNS text LANGUAGE plpgsql AS $$
BEGIN EXECUTE q; RETURN 'none'; EXCEPTION WHEN others THEN RETURN SQLSTATE; END $$;
CREATE OR REPLACE FUNCTION pg_temp.png() RETURNS bytea LANGUAGE sql AS $$
 SELECT '\x89504e470d0a1a0a0000000d49484452000000010000000108060000001f15c4890000000a49444154789c63000100000500010d0a2db40000000049454e44ae426082'::bytea $$;
SELECT set_config('ekmivo.workspace_id','aaaaaaaa-0000-4000-8000-000000000001',false),set_config('ekmivo.environment','live',false);
CREATE TEMP TABLE qg AS SELECT gateway_id id FROM briofold_gateway_accounts WHERE account_id='00000000-0000-4000-8000-0000000000a6';

SELECT pg_temp.ok(pg_temp.err($q$SELECT briofold_gateway_qr_set('aaaaaaaa-0000-4000-8000-000000000001','live',(SELECT id FROM qg),'\x0102'::bytea)$q$)='P7201','not a PNG refused');
SELECT pg_temp.ok((briofold_gateway_qr_set('aaaaaaaa-0000-4000-8000-000000000001','live',(SELECT id FROM qg),pg_temp.png())->>'has_qr')::boolean,'QR stored');
SELECT pg_temp.ok(briofold_gateway_qr_get('aaaaaaaa-0000-4000-8000-000000000001','live',(SELECT id FROM qg))=pg_temp.png(),'shop reads its QR');
SELECT pg_temp.ok((SELECT qr_object_key='gateway-qr/'||id||'.png' FROM briofold_gateways WHERE id=(SELECT id FROM qg)),'key named');
-- Checkout: only after a number of this gateway is picked, and only while awaiting payment
SELECT set_config('ekmivo.workspace_id','',false);
INSERT INTO payment_intents(id,amount_minor,expires_at) VALUES(md5('qr-int')::uuid,100000,now()+interval '1 hour');
INSERT INTO pg05_checkout_tokens VALUES(md5('qr-tok')||md5('qr-tok2'),'aaaaaaaa-0000-4000-8000-000000000001','live',md5('qr-int')::uuid);
SELECT pg_temp.ok(briofold_checkout_qr(md5('qr-tok')||md5('qr-tok2')) IS NULL,'no QR before a number is picked');
UPDATE briofold_gateways SET fixed_discount_minor=0,percent_discount_bp=0,fixed_charge_minor=0,percent_charge_bp=0,pause_enabled=false,status='active' WHERE id=(SELECT id FROM qg);
INSERT INTO payment_attempts(intent_id,receiving_account_id,payer_hmac,amount_minor,method,window_end,issued_at)
 VALUES(md5('qr-int')::uuid,'00000000-0000-4000-8000-0000000000a6',repeat('q',64),100000,'nagad',now()+interval '1 hour',now());
SELECT pg_temp.ok(briofold_checkout_qr(md5('qr-tok')||md5('qr-tok2'))=pg_temp.png(),'QR of the picked gateway');
SELECT pg_temp.ok((briofold_checkout_gateways(md5('qr-tok')||md5('qr-tok2'))->'attempt'->>'has_qr')::boolean,'checkout data says there is a QR');
SELECT pg_temp.ok(briofold_checkout_qr(repeat('0',64)) IS NULL,'unknown token');
-- Clear
SELECT set_config('ekmivo.workspace_id','aaaaaaaa-0000-4000-8000-000000000001',false);
SELECT pg_temp.ok(NOT (briofold_gateway_qr_set('aaaaaaaa-0000-4000-8000-000000000001','live',(SELECT id FROM qg),NULL)->>'has_qr')::boolean,'QR removed');
SELECT pg_temp.ok(briofold_checkout_qr(md5('qr-tok')||md5('qr-tok2')) IS NULL,'removed QR not served');
SELECT pg_temp.ok(has_function_privilege('ekmivo_finance_reader','briofold_checkout_qr(text)','EXECUTE'),'grant');
SELECT 'gateway qr 0281: all checks passed' AS result;
