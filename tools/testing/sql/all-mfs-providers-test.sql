-- Assertions for 0282 (after the full suite in one session: stub, production functions, 0272-0282 twice).
CREATE OR REPLACE FUNCTION pg_temp.ok(cond boolean,msg text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF cond IS NOT TRUE THEN RAISE EXCEPTION 'FAILED: %',msg; END IF; END $$;
CREATE OR REPLACE FUNCTION pg_temp.err(q text) RETURNS text LANGUAGE plpgsql AS $$
BEGIN EXECUTE q; RETURN 'none'; EXCEPTION WHEN others THEN RETURN SQLSTATE; END $$;
SELECT pg_temp.ok(cardinality(briofold_mfs_methods())=13 AND briofold_mfs_methods() @> ARRAY['bkash','nagad','rocket','upay','cellfin','mcash'],'13 wallets');
SELECT pg_temp.ok(briofold_mfs_methods() <@ (SELECT array_agg(code) FROM briofold_providers WHERE kind='mfs'),'same codes as the registry');
-- A Upay number, attempt and receipt are now allowed; an unknown method is not
INSERT INTO financial_receiving_accounts(id,workspace_id,environment,method) VALUES('00000000-0000-4000-8000-0000000000a7','aaaaaaaa-0000-4000-8000-000000000001','live','upay');
SELECT pg_temp.ok(pg_temp.err($q$INSERT INTO financial_receiving_accounts(workspace_id,environment,method) VALUES('aaaaaaaa-0000-4000-8000-000000000001','live','paypal')$q$)='23514','unknown method refused');
INSERT INTO financial_receipt_observations(receiving_account_id,payer_hmac,amount_minor,method,direction,original_transaction_at)
 VALUES('00000000-0000-4000-8000-0000000000a7',repeat('y',64),50000,'upay','incoming',now());
SELECT pg_temp.ok(EXISTS(SELECT 1 FROM financial_receipt_observations WHERE method='upay'),'upay receipt stored');
-- TrxID: one HMAC per wallet, as typed and upper-case, fits
INSERT INTO payment_intents(id,amount_minor,expires_at) VALUES(md5('mfs-int')::uuid,50000,now()+interval '1 hour');
INSERT INTO pg05_checkout_tokens VALUES(md5('mfs-tok')||md5('mfs-tok2'),'aaaaaaaa-0000-4000-8000-000000000001','live',md5('mfs-int')::uuid);
SELECT pg_temp.ok(briofold_proof_trx(md5('mfs-tok')||md5('mfs-tok2'),(SELECT array_agg(repeat(to_hex(g%16),64)) FROM generate_series(1,26) g)) IS NOT NULL,'26 TrxID HMACs accepted');
SELECT pg_temp.ok(pg_temp.err($q$SELECT briofold_proof_trx(md5('mfs-tok')||md5('mfs-tok2'),(SELECT array_agg(repeat('a',64)) FROM generate_series(1,41)))$q$)='22023','more than 40 refused');
SELECT 'all mfs providers 0282: all checks passed' AS result;
