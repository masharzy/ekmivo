-- Assertions for 0277 (after the full suite in one session: stub, production functions, 0272-0277).
CREATE OR REPLACE FUNCTION pg_temp.ok(cond boolean,msg text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF cond IS NOT TRUE THEN RAISE EXCEPTION 'FAILED: %',msg; END IF; END $$;
CREATE OR REPLACE FUNCTION pg_temp.err(q text) RETURNS text LANGUAGE plpgsql AS $$
BEGIN EXECUTE q; RETURN 'none'; EXCEPTION WHEN others THEN RETURN SQLSTATE; END $$;
-- A checkout (token = md5-like digest) whose customer gave payer x; the attempt ended two hours ago.
-- The SMS with the TrxID arrived 3 hours ago (outside any window). TrxID HMAC = repeat(letter,64).
CREATE OR REPLACE FUNCTION pg_temp.setup(tag text,due bigint,sent bigint,payer text,sms_payer text,account text DEFAULT 'a2') RETURNS text LANGUAGE plpgsql AS $$
DECLARE i uuid:=md5('trx-intent-'||tag)::uuid; d text:=md5('trx-token-'||tag)||md5('x'||tag);
BEGIN
 INSERT INTO payment_intents(id,amount_minor,expires_at) VALUES(i,due,now()+interval '1 day');
 INSERT INTO payment_attempts(intent_id,receiving_account_id,payer_hmac,amount_minor,window_start,window_end,issued_at)
  VALUES(i,('00000000-0000-4000-8000-0000000000'||account)::uuid,repeat(payer,64),due,now()-interval '2 hours 15 minutes',now()-interval '2 hours',now()-interval '2 hours 15 minutes');
 INSERT INTO financial_receipt_observations(receiving_account_id,payer_hmac,amount_minor,direction,original_transaction_at,provider_reference_hmac)
  VALUES(('00000000-0000-4000-8000-0000000000'||account)::uuid,repeat(sms_payer,64),sent,'incoming',now()-interval '3 hours',repeat(substr(md5(tag),1,1),64));
 INSERT INTO pg05_checkout_tokens VALUES(d,'aaaaaaaa-0000-4000-8000-000000000001','live',i);
 RETURN d;
END $$;
CREATE OR REPLACE FUNCTION pg_temp.ref(tag text) RETURNS text[] LANGUAGE sql AS $$ SELECT ARRAY[repeat(substr(md5(tag),1,1),64)] $$;
CREATE TEMP TABLE tk(tag text PRIMARY KEY,d text,res jsonb);

-- Input checks
SELECT pg_temp.ok(briofold_proof_trx(repeat('0',64),NULL) IS NULL,'unknown checkout');
INSERT INTO tk VALUES('bad',pg_temp.setup('bad',100000,100000,'w','w'));
SELECT pg_temp.ok(pg_temp.err($q$SELECT briofold_proof_trx((SELECT d FROM tk WHERE tag='bad'),ARRAY['nothex'])$q$)='22023','refs must be HMACs');

-- 1. Same sender, exact amount, SMS long before: paid (confirmed), SMS claimed
INSERT INTO tk VALUES('ok',pg_temp.setup('ok',100000,100000,'w','w'));
UPDATE tk SET res=briofold_proof_trx(d,pg_temp.ref('ok')) WHERE tag='ok';
SELECT pg_temp.ok((SELECT res->>'trx_result' FROM tk WHERE tag='ok')='matched','TrxID found without time limit');
SELECT pg_temp.ok(pg05_intent_state('aaaaaaaa-0000-4000-8000-000000000001','live',md5('trx-intent-ok')::uuid)='completed','checkout paid');
SELECT pg_temp.ok((SELECT decision_reason FROM briofold_payment_proofs WHERE intent_id=md5('trx-intent-ok')::uuid)='trx_id_match','recorded as TrxID match');
-- 2. The same TrxID for another checkout: the SMS is already claimed
INSERT INTO tk VALUES('reuse',pg_temp.setup('reuse',100000,100000,'w','w'));
UPDATE tk SET res=briofold_proof_trx(d,pg_temp.ref('ok')) WHERE tag='reuse';
SELECT pg_temp.ok((SELECT res->>'trx_result' FROM tk WHERE tag='reuse')='waiting'
 AND pg05_intent_state('aaaaaaaa-0000-4000-8000-000000000001','live',md5('trx-intent-reuse')::uuid)<>'completed','a used TrxID pays nothing twice');
-- 3. Different sender than the customer gave: Pending, not paid
INSERT INTO tk VALUES('stranger',pg_temp.setup('stranger',100000,100000,'w','z'));
UPDATE tk SET res=briofold_proof_trx(d,pg_temp.ref('stranger')) WHERE tag='stranger';
SELECT pg_temp.ok((SELECT res->>'trx_result' FROM tk WHERE tag='stranger')='pending_review'
 AND pg05_intent_state('aaaaaaaa-0000-4000-8000-000000000001','live',md5('trx-intent-stranger')::uuid)<>'completed','other sender -> Pending');
-- 4. Amount 50 Tk short, same sender: Pending (a2 tolerance is from the earlier tests; 50 Tk is outside any)
INSERT INTO tk VALUES('short',pg_temp.setup('short',100000,95000,'w','w'));
UPDATE tk SET res=briofold_proof_trx(d,pg_temp.ref('short')) WHERE tag='short';
SELECT pg_temp.ok((SELECT res->>'trx_result' FROM tk WHERE tag='short')='pending_review','short amount -> Pending');
SELECT pg_temp.ok((SELECT kind='underpaid' AND source='trx_id' AND state='open' FROM briofold_review_cases
 WHERE suggested_intent_id=md5('trx-intent-short')::uuid),'Pending case marked as TrxID');
-- 5. SMS on a number the checkout never offered: not used
INSERT INTO tk VALUES('othernum',pg_temp.setup('othernum',100000,100000,'w','w','a1'));
UPDATE tk SET res=briofold_proof_trx(d,pg_temp.ref('othernum')) WHERE tag='othernum';
SELECT pg_temp.ok((SELECT res->>'trx_result' FROM tk WHERE tag='othernum')='matched','same number is fine (control)');
INSERT INTO payment_intents(id,amount_minor,expires_at) VALUES(md5('trx-intent-wrongnum')::uuid,100000,now()+interval '1 day');
INSERT INTO payment_attempts(intent_id,receiving_account_id,payer_hmac,amount_minor,issued_at)
 VALUES(md5('trx-intent-wrongnum')::uuid,'00000000-0000-4000-8000-0000000000a2',repeat('w',64),100000,now());
INSERT INTO financial_receipt_observations(receiving_account_id,payer_hmac,amount_minor,direction,original_transaction_at,provider_reference_hmac)
 VALUES('00000000-0000-4000-8000-0000000000a1',repeat('w',64),100000,'incoming',now(),repeat('9',64));
INSERT INTO pg05_checkout_tokens VALUES(md5('wrongnum')||md5('wrongnum2'),'aaaaaaaa-0000-4000-8000-000000000001','live',md5('trx-intent-wrongnum')::uuid);
SELECT pg_temp.ok(briofold_proof_trx(md5('wrongnum')||md5('wrongnum2'),ARRAY[repeat('9',64)])->>'trx_result'='waiting','SMS on another number of the shop is not used');
-- 6. SMS arrives after the TrxID was given: found on the next check (Pending list read by the shop)
INSERT INTO payment_intents(id,amount_minor,expires_at) VALUES(md5('trx-intent-later')::uuid,100000,now()+interval '1 day');
INSERT INTO payment_attempts(intent_id,receiving_account_id,payer_hmac,amount_minor,issued_at)
 VALUES(md5('trx-intent-later')::uuid,'00000000-0000-4000-8000-0000000000a2',repeat('v',64),100000,now());
INSERT INTO pg05_checkout_tokens VALUES(md5('later')||md5('later2'),'aaaaaaaa-0000-4000-8000-000000000001','live',md5('trx-intent-later')::uuid);
SELECT pg_temp.ok(briofold_proof_trx(md5('later')||md5('later2'),ARRAY[repeat('8',64)])->>'trx_result'='waiting','nothing yet');
INSERT INTO financial_receipt_observations(receiving_account_id,payer_hmac,amount_minor,direction,original_transaction_at,provider_reference_hmac)
 VALUES('00000000-0000-4000-8000-0000000000a2',repeat('v',64),100000,'incoming',now(),repeat('8',64));
SELECT set_config('ekmivo.workspace_id','aaaaaaaa-0000-4000-8000-000000000001',false),set_config('ekmivo.environment','live',false);
SELECT briofold_review_list('aaaaaaaa-0000-4000-8000-000000000001','live','open');
SELECT pg_temp.ok(pg05_intent_state('aaaaaaaa-0000-4000-8000-000000000001','live',md5('trx-intent-later')::uuid)='completed','late SMS found when the shop opens Pending');
-- 7. Customer's own status poll re-checks too (no refs)
SELECT pg_temp.ok(briofold_proof_trx(md5('later')||md5('later2'),NULL)->>'state'='completed','status poll shows paid');
SELECT pg_temp.ok(NOT has_function_privilege('ekmivo_finance_reader','briofold_proof_trx_check(uuid,text,uuid)','EXECUTE')
 AND has_function_privilege('ekmivo_finance_reader','briofold_proof_trx(text,text[])','EXECUTE'),'grants');
SELECT 'trx id match 0277: all checks passed' AS result;
