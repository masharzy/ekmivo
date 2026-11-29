-- Assertions for 0279 (after the full suite in one session: stub, production functions, 0272-0279 twice).
CREATE OR REPLACE FUNCTION pg_temp.ok(cond boolean,msg text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF cond IS NOT TRUE THEN RAISE EXCEPTION 'FAILED: %',msg; END IF; END $$;
CREATE OR REPLACE FUNCTION pg_temp.err(q text) RETURNS text LANGUAGE plpgsql AS $$
BEGIN EXECUTE q; RETURN 'none'; EXCEPTION WHEN others THEN RETURN SQLSTATE; END $$;
SELECT set_config('ekmivo.workspace_id','aaaaaaaa-0000-4000-8000-000000000001',false),set_config('ekmivo.environment','live',false);

-- Number a6 (Nagad) in a new gateway with charges/discounts set per case.
INSERT INTO financial_receiving_accounts(id,workspace_id,environment,method,display_suffix)
 VALUES('00000000-0000-4000-8000-0000000000a6','aaaaaaaa-0000-4000-8000-000000000001','live','nagad','4321');
INSERT INTO pg06_account_configuration(account_id,deleted_at) VALUES('00000000-0000-4000-8000-0000000000a6',NULL);
CREATE TEMP TABLE cg AS SELECT briofold_gateway_save('aaaaaaaa-0000-4000-8000-000000000001','live',NULL,'{"provider":"nagad","type":"personal","label":"lines"}',NULL) j;
SELECT briofold_account_assign('aaaaaaaa-0000-4000-8000-000000000001','live','00000000-0000-4000-8000-0000000000a6',(SELECT (j->>'id')::uuid FROM cg));
UPDATE cg SET j=briofold_gateway_json(g) FROM briofold_gateways g WHERE g.id=(cg.j->>'id')::uuid;
CREATE OR REPLACE FUNCTION pg_temp.set(body text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN UPDATE cg SET j=briofold_gateway_save('aaaaaaaa-0000-4000-8000-000000000001','live',(j->>'id')::uuid,
 ('{"overpaid_tolerance_minor":0}'::jsonb||body::jsonb),(j->>'version')::bigint); END $$;
-- Checkout + token; pick a6; SMS for the given amount; run the matcher in its own statement.
CREATE OR REPLACE FUNCTION pg_temp.checkout(tag text,due bigint) RETURNS text LANGUAGE plpgsql AS $$
DECLARE d text:=md5('ctok-'||tag)||md5('ctok2-'||tag);
BEGIN
 INSERT INTO payment_intents(id,amount_minor,expires_at) VALUES(md5('cint-'||tag)::uuid,due,now()+interval '1 hour');
 INSERT INTO pg05_checkout_tokens VALUES(d,'aaaaaaaa-0000-4000-8000-000000000001','live',md5('cint-'||tag)::uuid);
 RETURN d;
END $$;
CREATE OR REPLACE FUNCTION pg_temp.pick(tag text) RETURNS void LANGUAGE sql AS $$
 INSERT INTO payment_attempts(intent_id,receiving_account_id,payer_hmac,amount_minor,method,window_end,issued_at)
 SELECT id,'00000000-0000-4000-8000-0000000000a6',md5('cp-'||tag)||md5('cq-'||tag),amount_minor,'nagad',now()+interval '1 hour',now()
 FROM payment_intents WHERE id=md5('cint-'||tag)::uuid $$;
CREATE OR REPLACE FUNCTION pg_temp.sms(tag text,sent bigint) RETURNS uuid LANGUAGE plpgsql AS $$
DECLARE ev uuid:=gen_random_uuid(); o uuid:=md5('cobs-'||tag)::uuid;
BEGIN
 INSERT INTO financial_inbound_events(id,workspace_id,environment) VALUES(ev,'aaaaaaaa-0000-4000-8000-000000000001','live');
 INSERT INTO financial_receipt_observations(id,receiving_account_id,payer_hmac,amount_minor,method,direction,original_transaction_at,inbound_event_id)
  VALUES(o,'00000000-0000-4000-8000-0000000000a6',md5('cp-'||tag)||md5('cq-'||tag),sent,'nagad','incoming',now(),ev);
 INSERT INTO pg07_receipt_results(workspace_id,environment,observation_id,status,reason)
  VALUES('aaaaaaaa-0000-4000-8000-000000000001','live',o,'pending','');
 RETURN o;
END $$;
CREATE OR REPLACE FUNCTION pg_temp.state(tag text) RETURNS text LANGUAGE sql AS $$
 SELECT pg05_intent_state('aaaaaaaa-0000-4000-8000-000000000001','live',md5('cint-'||tag)::uuid) $$;
CREATE OR REPLACE FUNCTION pg_temp.att(tag text) RETURNS payment_attempts LANGUAGE sql AS $$
 SELECT * FROM payment_attempts WHERE intent_id=md5('cint-'||tag)::uuid $$;
CREATE TEMP TABLE cr(tag text PRIMARY KEY,res text);

SELECT pg_temp.ok(position('a.amount_minor)-a.charge_minor' IN pg_get_functiondef('pg07_match(uuid,bigint)'::regprocedure))>0
 AND position('briofold_intent_discount' IN pg_get_functiondef('pg05_intent_state(uuid,text,uuid)'::regprocedure))>0,'functions edited once');
SELECT pg_temp.ok((SELECT bool_and(charge_minor=0 AND discount_minor=0) FROM payment_attempts),'old attempts: no lines');

-- 1. No charge/discount: pays as before
INSERT INTO cr VALUES('plain',NULL);
SELECT pg_temp.checkout('plain',100000); SELECT pg_temp.pick('plain');
SELECT pg_temp.ok((SELECT amount_minor=100000 AND base_amount_minor=100000 AND charge_minor=0 FROM pg_temp.att('plain')),'plain amount');
SELECT pg_temp.sms('plain',100000); UPDATE cr SET res=pg07_match(md5('cobs-plain')::uuid,1) WHERE tag='plain';
SELECT pg_temp.ok(pg_temp.state('plain')='completed','plain paid');

-- 2. 2% charge on 1000 Tk: customer sends 1020, order paid at 1000, 20 stays on the payment
SELECT pg_temp.set('{"percent_charge_bp":200}');
INSERT INTO cr VALUES('charge',NULL);
SELECT pg_temp.checkout('charge',100000);
SELECT pg_temp.ok((SELECT g->'lines'->>'payable_minor'='102000' AND g->'lines'->>'charge_minor'='2000' AND g->>'suffix'='4321'
  AND g->>'reason' IS NULL FROM jsonb_array_elements(briofold_checkout_gateways(md5('ctok-charge')||md5('ctok2-charge'))->'gateways') g
  WHERE g->>'account_id'='00000000-0000-4000-8000-0000000000a6'),'checkout page shows 1020 with a 20 charge line');
SELECT pg_temp.pick('charge');
SELECT pg_temp.ok((SELECT amount_minor=102000 AND base_amount_minor=100000 AND charge_minor=2000 AND discount_minor=0 FROM pg_temp.att('charge')),'attempt 1020 = 1000 + 20');
SELECT pg_temp.ok((briofold_checkout_gateways(md5('ctok-charge')||md5('ctok2-charge'))->'attempt'->>'payable_minor')='102000','picked number shows 1020');
SELECT pg_temp.sms('charge',100000); UPDATE cr SET res=pg07_match(md5('cobs-charge')::uuid,1) WHERE tag='charge';
SELECT pg_temp.ok(pg_temp.state('charge')<>'completed','1000 without the charge is not enough');
INSERT INTO cr VALUES('charge2',NULL);
SELECT pg_temp.checkout('charge2',100000); SELECT pg_temp.pick('charge2');
SELECT pg_temp.sms('charge2',102000); UPDATE cr SET res=pg07_match(md5('cobs-charge2')::uuid,1) WHERE tag='charge2';
SELECT pg_temp.ok(pg_temp.state('charge2')='completed','1020 pays the order');
SELECT pg_temp.ok((SELECT l.amount_minor=100000 AND p.verified_amount_minor=102000 FROM financial_allocations l
 JOIN financial_payments p ON p.id=l.payment_id WHERE l.intent_id=md5('cint-charge2')::uuid),'allocated 1000, payment 1020');

-- 3. 50 Tk fixed discount: customer sends 950, order paid
SELECT pg_temp.set('{"fixed_discount_minor":5000}');
INSERT INTO cr VALUES('disc',NULL);
SELECT pg_temp.checkout('disc',100000); SELECT pg_temp.pick('disc');
SELECT pg_temp.ok((SELECT amount_minor=95000 AND discount_minor=5000 AND charge_minor=0 FROM pg_temp.att('disc')),'attempt 950 = 1000 - 50');
SELECT pg_temp.sms('disc',95000); UPDATE cr SET res=pg07_match(md5('cobs-disc')::uuid,1) WHERE tag='disc';
SELECT pg_temp.ok(pg_temp.state('disc')='completed','950 pays the order with the discount');
SELECT pg_temp.ok((SELECT sum(amount_minor) FROM financial_allocations WHERE intent_id=md5('cint-disc')::uuid)=95000
 AND briofold_intent_discount('aaaaaaaa-0000-4000-8000-000000000001','live',md5('cint-disc')::uuid)=5000,'950 allocated + 50 discount line');
-- discount line counts only after a verified payment: an unpaid discounted checkout is not completed
INSERT INTO cr VALUES('disc0',NULL);
SELECT pg_temp.checkout('disc0',100000); SELECT pg_temp.pick('disc0');
SELECT pg_temp.ok(pg_temp.state('disc0')='awaiting_payment','unpaid discount does not complete');

-- 4. Discount + charge both: net line; payable never below 1 Tk
SELECT pg_temp.set('{"fixed_discount_minor":1000,"fixed_charge_minor":3000}');
INSERT INTO cr VALUES('both',NULL);
SELECT pg_temp.checkout('both',100000); SELECT pg_temp.pick('both');
SELECT pg_temp.ok((SELECT amount_minor=102000 AND charge_minor=2000 AND discount_minor=0 FROM pg_temp.att('both')),'net 20 charge');
SELECT pg_temp.set('{"fixed_discount_minor":200000}');
SELECT pg_temp.checkout('free',100000);
SELECT pg_temp.ok((SELECT g->>'reason' FROM jsonb_array_elements(briofold_checkout_gateways(md5('ctok-free')||md5('ctok2-free'))->'gateways') g
  WHERE g->>'account_id'='00000000-0000-4000-8000-0000000000a6')='PAYABLE_NOT_POSITIVE','not offered when nothing to pay');
SELECT pg_temp.ok(pg_temp.err($q$SELECT pg_temp.pick('free')$q$)='23514','no number when nothing to pay');

-- 5. Checkout page data: paused gateway is listed with its reason and end time; no phone numbers anywhere
SELECT pg_temp.set(format('{"pause_enabled":true,"pause_start":"%s","pause_end":"%s"}',
 to_char((now() AT TIME ZONE 'Asia/Dhaka')-interval '1 hour','HH24:MI'),to_char((now() AT TIME ZONE 'Asia/Dhaka')+interval '1 hour','HH24:MI')));
SELECT pg_temp.checkout('paused',100000);
SELECT pg_temp.ok((SELECT g->>'reason'='PAUSED' AND g->>'pause_end' IS NOT NULL FROM jsonb_array_elements(briofold_checkout_gateways(md5('ctok-paused')||md5('ctok2-paused'))->'gateways') g
  WHERE g->>'account_id'='00000000-0000-4000-8000-0000000000a6'),'paused shown with end time');
SELECT pg_temp.ok(briofold_checkout_gateways(repeat('0',64)) IS NULL,'unknown token');
SELECT pg_temp.ok(has_function_privilege('ekmivo_finance_reader','briofold_checkout_gateways(text)','EXECUTE')
 AND NOT has_function_privilege('ekmivo_finance_reader','briofold_intent_discount(uuid,text,uuid)','EXECUTE'),'grants');
SELECT 'checkout lines 0279: all checks passed' AS result;
