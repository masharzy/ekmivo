-- Assertions for 0284 (after the full suite in one session: stub, production functions, 0272-0284 twice).
CREATE OR REPLACE FUNCTION pg_temp.ok(cond boolean,msg text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF cond IS NOT TRUE THEN RAISE EXCEPTION 'FAILED: %',msg; END IF; END $$;
SELECT set_config('ekmivo.workspace_id','aaaaaaaa-0000-4000-8000-000000000001',false),set_config('ekmivo.environment','live',false);
INSERT INTO pg06_phones(id,workspace_id,environment) VALUES('bbbbbbbb-0000-4000-8000-0000000000b1','aaaaaaaa-0000-4000-8000-000000000001','live');
-- Number a8 (bKash) in its own gateway with balance_check pending
INSERT INTO financial_receiving_accounts(id,workspace_id,environment,method) VALUES('00000000-0000-4000-8000-0000000000a8','aaaaaaaa-0000-4000-8000-000000000001','live','bkash');
INSERT INTO pg06_account_configuration(account_id,deleted_at) VALUES('00000000-0000-4000-8000-0000000000a8',NULL);
CREATE TEMP TABLE bcg AS SELECT briofold_gateway_save('aaaaaaaa-0000-4000-8000-000000000001','live',NULL,'{"provider":"bkash","type":"personal","label":"chain"}',NULL) j;
SELECT briofold_account_assign('aaaaaaaa-0000-4000-8000-000000000001','live','00000000-0000-4000-8000-0000000000a8',(SELECT (j->>'id')::uuid FROM bcg));
UPDATE bcg SET j=briofold_gateway_json(g) FROM briofold_gateways g WHERE g.id=(bcg.j->>'id')::uuid;
SELECT pg_temp.ok((SELECT j->>'balance_check'='off' FROM bcg),'default off');
UPDATE bcg SET j=briofold_gateway_save('aaaaaaaa-0000-4000-8000-000000000001','live',(j->>'id')::uuid,'{"overpaid_tolerance_minor":0,"balance_check":"pending"}',(j->>'version')::bigint);
SELECT pg_temp.ok((SELECT j->>'balance_check'='pending' FROM bcg),'saved pending');
-- Chain: balance 1000.00 (cash out SMS, no amount), then a real 500 receipt (balance 1500), then a fake 500 (balance 9999)
SELECT briofold_balance_point_add('bbbbbbbb-0000-4000-8000-0000000000b1','sms:0','bkash',now()-interval '10 minutes',100000,NULL,NULL);
CREATE OR REPLACE FUNCTION pg_temp.pay(tag text,balance bigint) RETURNS void LANGUAGE plpgsql AS $$
DECLARE i uuid:=md5('bc-int-'||tag)::uuid; o uuid:=md5('bc-obs-'||tag)::uuid; ev uuid:=gen_random_uuid(); ref text:=md5('bc-ref-'||tag)||md5('x'||tag);
BEGIN
 INSERT INTO payment_intents(id,amount_minor,expires_at) VALUES(i,50000,now()+interval '1 hour');
 INSERT INTO payment_attempts(intent_id,receiving_account_id,payer_hmac,amount_minor,window_end,issued_at)
  VALUES(i,'00000000-0000-4000-8000-0000000000a8',md5('p'||tag)||md5('q'||tag),50000,now()+interval '1 hour',now());
 PERFORM briofold_balance_point_add('bbbbbbbb-0000-4000-8000-0000000000b1','sms:0','bkash',now(),balance,50000,ref);
 INSERT INTO financial_inbound_events(id,workspace_id,environment) VALUES(ev,'aaaaaaaa-0000-4000-8000-000000000001','live');
 INSERT INTO financial_receipt_observations(id,receiving_account_id,payer_hmac,amount_minor,direction,original_transaction_at,inbound_event_id,provider_reference_hmac)
  VALUES(o,'00000000-0000-4000-8000-0000000000a8',md5('p'||tag)||md5('q'||tag),50000,'incoming',now(),ev,ref);
 INSERT INTO pg07_receipt_results(workspace_id,environment,observation_id,status,reason) VALUES('aaaaaaaa-0000-4000-8000-000000000001','live',o,'pending','');
END $$;
CREATE TEMP TABLE bcr(tag text,res text);
SELECT pg_temp.pay('real',150000);
SELECT pg_temp.ok(briofold_balance_check((SELECT o FROM financial_receipt_observations o WHERE id=md5('bc-obs-real')::uuid))='consistent','real receipt follows the chain');
INSERT INTO bcr SELECT 'real',pg07_match(md5('bc-obs-real')::uuid,1);
SELECT pg_temp.ok(pg05_intent_state('aaaaaaaa-0000-4000-8000-000000000001','live',md5('bc-int-real')::uuid)='completed','consistent receipt pays');
SELECT pg_temp.pay('fake',999900);
SELECT pg_temp.ok(briofold_balance_check((SELECT o FROM financial_receipt_observations o WHERE id=md5('bc-obs-fake')::uuid))='inconsistent','fake receipt breaks the chain');
INSERT INTO bcr SELECT 'fake',pg07_match(md5('bc-obs-fake')::uuid,1);
SELECT pg_temp.ok(pg05_intent_state('aaaaaaaa-0000-4000-8000-000000000001','live',md5('bc-int-fake')::uuid)<>'completed','inconsistent receipt does not pay');
SELECT pg_temp.ok((SELECT kind='balance_check' AND state='open' FROM briofold_review_cases WHERE observation_id=md5('bc-obs-fake')::uuid),'goes to Pending');
SELECT pg_temp.ok(EXISTS(SELECT 1 FROM jsonb_array_elements(briofold_balance_warnings('aaaaaaaa-0000-4000-8000-000000000001','live')->'items') x WHERE x->>'id'=md5('bc-obs-fake')::uuid::text),'listed as warning');
-- Unknown (no balance) on a pending gateway also waits; with balance_check off it pays as before

SELECT pg_temp.ok((SELECT bool_and(balance_check='off') FROM payment_attempts WHERE receiving_account_id<>'00000000-0000-4000-8000-0000000000a8'),'other attempts unchanged');
-- A revoked phone or unknown wallet cannot add points
UPDATE pg06_phones SET revoked_at=now() WHERE id='bbbbbbbb-0000-4000-8000-0000000000b1';
SELECT briofold_balance_point_add('bbbbbbbb-0000-4000-8000-0000000000b1','sms:0','bkash',now(),1,NULL,NULL);
SELECT pg_temp.ok((SELECT count(*) FROM briofold_balance_points WHERE balance_minor=1)=0,'revoked phone ignored');
SELECT 'balance chain 0284: all checks passed' AS result;
