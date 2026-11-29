-- Assertions for 0278 (after the full suite in one session: stub, production functions, 0272-0278 twice).
CREATE OR REPLACE FUNCTION pg_temp.ok(cond boolean,msg text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF cond IS NOT TRUE THEN RAISE EXCEPTION 'FAILED: %',msg; END IF; END $$;
CREATE OR REPLACE FUNCTION pg_temp.err(q text) RETURNS text LANGUAGE plpgsql AS $$
BEGIN EXECUTE q; RETURN 'none'; EXCEPTION WHEN others THEN RETURN SQLSTATE; END $$;
SELECT set_config('ekmivo.workspace_id','aaaaaaaa-0000-4000-8000-000000000001',false),set_config('ekmivo.environment','live',false);

-- Number a5 (bKash) in its own new gateway.
INSERT INTO financial_receiving_accounts(id,workspace_id,environment,method)
 VALUES('00000000-0000-4000-8000-0000000000a5','aaaaaaaa-0000-4000-8000-000000000001','live','bkash');
INSERT INTO pg06_account_configuration(account_id,deleted_at) VALUES('00000000-0000-4000-8000-0000000000a5',NULL);
CREATE TEMP TABLE vg AS SELECT briofold_gateway_save('aaaaaaaa-0000-4000-8000-000000000001','live',NULL,'{"provider":"bkash","type":"personal","label":"verify"}',NULL) j;
SELECT briofold_account_assign('aaaaaaaa-0000-4000-8000-000000000001','live','00000000-0000-4000-8000-0000000000a5',(SELECT (j->>'id')::uuid FROM vg));
UPDATE vg SET j=briofold_gateway_json(g) FROM briofold_gateways g WHERE g.id=(vg.j->>'id')::uuid;
-- Save settings on the a5 gateway (every field each time, like the dashboard will).
CREATE OR REPLACE FUNCTION pg_temp.set(body text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN UPDATE vg SET j=briofold_gateway_save('aaaaaaaa-0000-4000-8000-000000000001','live',(j->>'id')::uuid,
 ('{"overpaid_tolerance_minor":0}'::jsonb||body::jsonb),(j->>'version')::bigint); END $$;
CREATE OR REPLACE FUNCTION pg_temp.bad(body text) RETURNS text LANGUAGE sql AS $$
 SELECT pg_temp.err(format('SELECT briofold_gateway_save(%L,%L,%L::uuid,%L::jsonb,%s)','aaaaaaaa-0000-4000-8000-000000000001','live',
  (SELECT j->>'id' FROM vg),body,(SELECT j->>'version' FROM vg))) $$;
-- A checkout on a5 for a payer of its own, its SMS (same payer, given amount) waiting for the matcher; returns the receipt id.
CREATE OR REPLACE FUNCTION pg_temp.pay(tag text,due bigint,sent bigint) RETURNS uuid LANGUAGE plpgsql AS $$
DECLARE i uuid:=md5('vintent-'||tag)::uuid; ev uuid:=gen_random_uuid(); o uuid:=md5('vobs-'||tag)::uuid;
BEGIN
 INSERT INTO payment_intents(id,amount_minor,expires_at) VALUES(i,due,now()+interval '1 hour');
 INSERT INTO payment_attempts(intent_id,receiving_account_id,payer_hmac,amount_minor,window_end,issued_at)
  VALUES(i,'00000000-0000-4000-8000-0000000000a5',md5('p'||tag)||md5('q'||tag),due,now()+interval '1 hour',now());
 INSERT INTO financial_inbound_events(id,workspace_id,environment) VALUES(ev,'aaaaaaaa-0000-4000-8000-000000000001','live');
 INSERT INTO financial_receipt_observations(id,receiving_account_id,payer_hmac,amount_minor,direction,original_transaction_at,inbound_event_id,provider_reference_hmac)
  VALUES(o,'00000000-0000-4000-8000-0000000000a5',md5('p'||tag)||md5('q'||tag),sent,'incoming',now(),ev,md5(tag)||md5(tag));
 INSERT INTO pg07_receipt_results(workspace_id,environment,observation_id,status,reason)
  VALUES('aaaaaaaa-0000-4000-8000-000000000001','live',o,'pending','');
 RETURN o;
END $$;
CREATE OR REPLACE FUNCTION pg_temp.state(tag text) RETURNS text LANGUAGE sql AS $$
 SELECT pg05_intent_state('aaaaaaaa-0000-4000-8000-000000000001','live',md5('vintent-'||tag)::uuid) $$;
CREATE TEMP TABLE vr(tag text PRIMARY KEY,o uuid,res text);

-- Defaults are today's behaviour
SELECT pg_temp.ok((SELECT j->>'verify_method'='sender' AND (j->>'pending_enabled')::boolean AND NOT (j->>'pause_enabled')::boolean
 AND j->'payment_window_minutes'='null' AND j->'auto_pending_above_minor'='null' AND NOT (j->>'paused_now')::boolean FROM vg),'defaults');
SELECT pg_temp.ok((SELECT bool_and(verify_method='sender' AND pending_enabled AND auto_pending_above_minor IS NULL) FROM payment_attempts),'old attempts unchanged');
SELECT pg_temp.ok(position('briofold_attempt_window_over' IN pg_get_functiondef('pg05_intent_state(uuid,text,uuid)'::regprocedure))>0
 AND position('auto_pending_above_limit' IN pg_get_functiondef('pg07_match(uuid,bigint)'::regprocedure))>0,'functions edited once');
-- Invalid settings
SELECT pg_temp.ok(pg_temp.bad('{"verify_method":"unique_amount"}')='P7201','unknown method');
SELECT pg_temp.ok(pg_temp.bad('{"payment_window_minutes":0}')='P7201','window 0 refused');
SELECT pg_temp.ok(pg_temp.bad('{"pending_enabled":false,"auto_pending_above_minor":50000}')='P7201','auto-pending needs Pending on');
SELECT pg_temp.ok(pg_temp.bad('{"pause_enabled":true,"pause_start":"23:00","pause_end":"23:00"}')='P7201','pause start = end');
SELECT pg_temp.ok(pg_temp.bad('{"pause_enabled":true,"pause_start":"25:00","pause_end":"06:00"}')='P7201','bad time');
SELECT pg_temp.ok(pg_temp.bad('{"pending_enabled":"yes"}')='P7201','pending must be true/false');

-- 1. Payment window 5 minutes: SMS accepted 5 minutes from the number pick; then the checkout shows expired
SELECT pg_temp.set('{"payment_window_minutes":5}');
INSERT INTO vr VALUES('win',pg_temp.pay('win',100000,100000));
SELECT pg_temp.ok((SELECT window_end<=issued_at+interval '5 minutes' FROM payment_attempts WHERE intent_id=md5('vintent-win')::uuid),'window cut to 5 minutes');
INSERT INTO payment_intents(id,amount_minor,expires_at) VALUES(md5('vintent-winold')::uuid,100000,now()+interval '1 hour');
INSERT INTO payment_attempts(intent_id,receiving_account_id,payer_hmac,amount_minor,window_start,window_end,issued_at)
 VALUES(md5('vintent-winold')::uuid,'00000000-0000-4000-8000-0000000000a5',repeat('j',64),100000,now()-interval '10 minutes',now()+interval '1 hour',now()-interval '10 minutes');
SELECT pg_temp.ok(pg_temp.state('winold')='expired' AND pg_temp.state('win')='awaiting_payment','window over -> expired');
UPDATE vr SET res=pg07_match(o,1) WHERE tag='win';
SELECT pg_temp.ok(pg_temp.state('win')='completed','SMS inside the window still pays');
-- the window never extends a checkout: 2 days on a 1 hour checkout stays 1 hour
SELECT pg_temp.set('{"payment_window_minutes":2880}');
INSERT INTO vr VALUES('winlong',pg_temp.pay('winlong',100000,100000));
SELECT pg_temp.ok((SELECT window_end<=now()+interval '1 hour' FROM payment_attempts WHERE intent_id=md5('vintent-winlong')::uuid),'never longer than the checkout');
UPDATE vr SET res=pg07_match(o,1) WHERE tag='winlong';

-- 2. TrxID method: the SMS alone does not complete; the customer's TrxID does
SELECT pg_temp.set('{"verify_method":"trx_id"}');
INSERT INTO vr VALUES('trx',pg_temp.pay('trx',100000,100000));
UPDATE vr SET res=pg07_match(o,1) WHERE tag='trx';
SELECT pg_temp.ok((SELECT res FROM vr WHERE tag='trx')='unmatched' AND pg_temp.state('trx')='awaiting_payment','SMS alone does not pay a TrxID gateway');
INSERT INTO pg05_checkout_tokens VALUES(md5('vtok-trx')||md5('vtok-trx2'),'aaaaaaaa-0000-4000-8000-000000000001','live',md5('vintent-trx')::uuid);
SELECT pg_temp.ok(briofold_proof_trx(md5('vtok-trx')||md5('vtok-trx2'),ARRAY[md5('trx')||md5('trx')])->>'trx_result'='matched','TrxID matched');
SELECT pg_temp.ok(pg_temp.state('trx')='completed','TrxID completes it');
-- attempt keeps its settings when the gateway changes later
SELECT pg_temp.set('{}');
SELECT pg_temp.ok((SELECT verify_method FROM payment_attempts WHERE intent_id=md5('vintent-trx')::uuid)='trx_id','snapshot kept');

-- 3. Auto-pending above 500 Tk: an exact 1000 Tk SMS goes to Pending, the shop approves it
SELECT pg_temp.set('{"auto_pending_above_minor":50000}');
INSERT INTO vr VALUES('big',pg_temp.pay('big',100000,100000));
UPDATE vr SET res=pg07_match(o,1) WHERE tag='big';
SELECT pg_temp.ok((SELECT reason FROM pg07_receipt_results WHERE observation_id=md5('vobs-big')::uuid)='auto_pending_above_limit'
 AND pg_temp.state('big')='awaiting_payment','above the limit is not automatic');
SELECT pg_temp.ok((SELECT kind='above_limit' AND state='open' AND suggested_intent_id=md5('vintent-big')::uuid FROM briofold_review_cases
 WHERE observation_id=md5('vobs-big')::uuid),'Pending case above_limit');
SELECT briofold_review_approve('aaaaaaaa-0000-4000-8000-000000000001','live',
 (SELECT id FROM briofold_review_cases WHERE observation_id=md5('vobs-big')::uuid),md5('vintent-big')::uuid);
SELECT pg_temp.ok(pg_temp.state('big')='completed','approved by the shop');
INSERT INTO vr VALUES('small',pg_temp.pay('small',40000,40000));
UPDATE vr SET res=pg07_match(o,1) WHERE tag='small';
SELECT pg_temp.ok(pg_temp.state('small')='completed','below the limit stays automatic');
-- TrxID above the limit -> Pending too
INSERT INTO payment_intents(id,amount_minor,expires_at) VALUES(md5('vintent-trxbig')::uuid,100000,now()+interval '1 hour');
INSERT INTO payment_attempts(intent_id,receiving_account_id,payer_hmac,amount_minor,issued_at)
 VALUES(md5('vintent-trxbig')::uuid,'00000000-0000-4000-8000-0000000000a5',repeat('m',64),100000,now());
INSERT INTO financial_receipt_observations(receiving_account_id,payer_hmac,amount_minor,direction,original_transaction_at,provider_reference_hmac)
 VALUES('00000000-0000-4000-8000-0000000000a5',repeat('m',64),100000,'incoming',now()-interval '1 day',repeat('6',64));
INSERT INTO pg05_checkout_tokens VALUES(md5('vtok-trxbig')||md5('x'),'aaaaaaaa-0000-4000-8000-000000000001','live',md5('vintent-trxbig')::uuid);
SELECT pg_temp.ok(briofold_proof_trx(md5('vtok-trxbig')||md5('x'),ARRAY[repeat('6',64)])->>'trx_result'='pending_review','TrxID above the limit -> Pending');
SELECT pg_temp.ok((SELECT kind FROM briofold_review_cases WHERE suggested_intent_id=md5('vintent-trxbig')::uuid)='above_limit','case above_limit');

-- 4. Pending off: an underpaid SMS does not open a Pending case; a mismatched TrxID is answered "mismatch"
SELECT pg_temp.set('{"pending_enabled":false}');
INSERT INTO vr VALUES('under',pg_temp.pay('under',100000,90000));
UPDATE vr SET res=pg07_match(o,1) WHERE tag='under';
SELECT briofold_review_sync('aaaaaaaa-0000-4000-8000-000000000001','live');
SELECT pg_temp.ok(NOT EXISTS(SELECT 1 FROM briofold_review_cases WHERE observation_id=md5('vobs-under')::uuid)
 AND pg_temp.state('under')='awaiting_payment','no Pending case when Pending is off');
INSERT INTO payment_intents(id,amount_minor,expires_at) VALUES(md5('vintent-trxoff')::uuid,100000,now()+interval '1 hour');
INSERT INTO payment_attempts(intent_id,receiving_account_id,payer_hmac,amount_minor,issued_at)
 VALUES(md5('vintent-trxoff')::uuid,'00000000-0000-4000-8000-0000000000a5',repeat('n',64),100000,now());
INSERT INTO financial_receipt_observations(receiving_account_id,payer_hmac,amount_minor,direction,original_transaction_at,provider_reference_hmac)
 VALUES('00000000-0000-4000-8000-0000000000a5',repeat('n',64),50000,'incoming',now(),repeat('5',64));
INSERT INTO pg05_checkout_tokens VALUES(md5('vtok-trxoff')||md5('x'),'aaaaaaaa-0000-4000-8000-000000000001','live',md5('vintent-trxoff')::uuid);
SELECT pg_temp.ok(briofold_proof_trx(md5('vtok-trxoff')||md5('x'),ARRAY[repeat('5',64)])->>'trx_result'='mismatch','TrxID mismatch answered');
SELECT pg_temp.ok(briofold_proof_trx(md5('vtok-trxoff')||md5('x'),ARRAY[repeat('4',64)])->>'trx_result'='waiting','customer may try another TrxID');

-- 5. Pause hours around now (Dhaka): not offered, no number given out; disabled gateway the same
SELECT pg_temp.set(format('{"pause_enabled":true,"pause_start":"%s","pause_end":"%s"}',
 to_char((now() AT TIME ZONE 'Asia/Dhaka')-interval '1 hour','HH24:MI'),to_char((now() AT TIME ZONE 'Asia/Dhaka')+interval '1 hour','HH24:MI')));
SELECT pg_temp.ok((SELECT (j->>'paused_now')::boolean FROM vg),'paused now');
SELECT pg_temp.ok(briofold_gateway_quote('aaaaaaaa-0000-4000-8000-000000000001','live',(SELECT (j->>'id')::uuid FROM vg),100000)->>'reason'='PAUSED','quote says paused');
SELECT pg_temp.ok(pg_temp.err($q$INSERT INTO payment_attempts(intent_id,receiving_account_id,amount_minor,issued_at)
 VALUES(md5('vintent-paused')::uuid,'00000000-0000-4000-8000-0000000000a5',100000,now())$q$)='23514','no number while paused');
SELECT pg_temp.ok(NOT briofold_gateway_paused((SELECT g FROM briofold_gateways g WHERE id=(SELECT (j->>'id')::uuid FROM vg)),now()+interval '3 hours'),'open again later');
SELECT pg_temp.set(format('{"pause_enabled":true,"pause_start":"%s","pause_end":"%s"}',
 to_char((now() AT TIME ZONE 'Asia/Dhaka')+interval '1 hour','HH24:MI'),to_char((now() AT TIME ZONE 'Asia/Dhaka')+interval '2 hours','HH24:MI')));
SELECT pg_temp.ok(NOT (SELECT (j->>'paused_now')::boolean FROM vg),'outside the pause hours');
SELECT pg_temp.set('{"status":"disabled"}');
SELECT pg_temp.ok(pg_temp.err($q$INSERT INTO payment_attempts(intent_id,receiving_account_id,amount_minor,issued_at)
 VALUES(md5('vintent-paused')::uuid,'00000000-0000-4000-8000-0000000000a5',100000,now())$q$)='23514','no number from a disabled gateway');
SELECT 'gateway verification 0278: all checks passed' AS result;
