-- Assertions for 0276 (fresh database: stub, production functions, 0272-0276).
CREATE OR REPLACE FUNCTION pg_temp.ok(cond boolean,msg text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF cond IS NOT TRUE THEN RAISE EXCEPTION 'FAILED: %',msg; END IF; END $$;
-- Shop A: bKash numbers a1 and a2 (both active), Nagad a3 only. One forwarding phone for the shop.
INSERT INTO pg06_phones(id,workspace_id,environment,public_key,claimed_at,heartbeat_at)
 VALUES('55555555-0000-4000-8000-000000000001','aaaaaaaa-0000-4000-8000-000000000001','live','k',now(),now()),
       ('55555555-0000-4000-8000-000000000002','aaaaaaaa-0000-4000-8000-000000000001','live','k',now(),now());
UPDATE pg06_phones SET revoked_at=now() WHERE id='55555555-0000-4000-8000-000000000002';
CREATE OR REPLACE FUNCTION pg_temp.attempt(account text,payer text,due bigint,started interval,ends interval) RETURNS void LANGUAGE sql AS $$
 INSERT INTO payment_intents(id,amount_minor) VALUES(md5(payer||due||started::text)::uuid,due);
 INSERT INTO payment_attempts(intent_id,receiving_account_id,payer_hmac,amount_minor,window_start,window_end,issued_at)
 VALUES(md5(payer||due||started::text)::uuid,('00000000-0000-4000-8000-0000000000'||account)::uuid,repeat(payer,64),due,now()+started,now()+ends,now()+started) $$;
CREATE OR REPLACE FUNCTION pg_temp.pick(payer text,amount bigint,method text DEFAULT 'bkash',phone text DEFAULT '1') RETURNS text LANGUAGE sql AS $$
 SELECT right(pg06_phone_candidate(('55555555-0000-4000-8000-00000000000'||phone)::uuid,method,repeat(payer,64),amount,now(),'minute'),2) $$;

SELECT pg_temp.ok(position('0276 attribution' IN pg_get_functiondef('pg06_phone_candidate(uuid,text,text,bigint,timestamptz,text)'::regprocedure))>0,'0276 applied');
-- 1. Exact amount: the checkout's number (unchanged)
SELECT pg_temp.attempt('a2','p',100000,'-1 minute','14 minutes');
SELECT pg_temp.ok(pg_temp.pick('p',100000)='a2','exact amount -> checkout number');
-- 2. 10 Tk short: before 0276 the shop's first number (a1); now the payer's checkout number
SELECT pg_temp.attempt('a2','q',100000,'-1 minute','14 minutes');
SELECT pg_temp.ok(pg_temp.pick('q',99000)='a2','short payment -> the payer''s checkout number');
-- 3. Late SMS (window ended), same payer: latest checkout in 24 hours
SELECT pg_temp.attempt('a2','r',100000,'-2 hours','-1 hour');
SELECT pg_temp.ok(pg_temp.pick('r',100000)='a2','late SMS -> the payer''s latest checkout number');
-- 4. Two open checkouts of one payer on two numbers, amount fits neither: the latest one
SELECT pg_temp.attempt('a1','s',50000,'-3 minutes','12 minutes');
SELECT pg_temp.attempt('a2','s',70000,'-1 minute','14 minutes');
SELECT pg_temp.ok(pg_temp.pick('s',60000)='a2','two numbers -> latest checkout');
-- 5. Unknown payer: Nagad has one number -> it; bKash has two -> first number as before
SELECT pg_temp.ok(pg_temp.pick('t',100000,'nagad')='a3','only number of the method');
SELECT pg_temp.ok(pg_temp.pick('t',100000)='a1','no clue and two numbers: unchanged fallback');
-- 6. Old checkouts older than a day are not used
SELECT pg_temp.attempt('a2','u',100000,'-30 hours','-29 hours');
SELECT pg_temp.ok(pg_temp.pick('u',100000)='a1','checkout older than 24 hours ignored');
-- 7. Revoked phone gives nothing
SELECT pg_temp.ok(pg_temp.pick('p',100000,'bkash','2') IS NULL,'revoked phone');
SELECT 'phone attribution 0276: all checks passed' AS result;
