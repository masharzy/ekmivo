-- Assertions for 0283 (after the full suite in one session: stub, production functions, 0272-0283 twice).
CREATE OR REPLACE FUNCTION pg_temp.ok(cond boolean,msg text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF cond IS NOT TRUE THEN RAISE EXCEPTION 'FAILED: %',msg; END IF; END $$;
CREATE OR REPLACE FUNCTION pg_temp.err(q text) RETURNS text LANGUAGE plpgsql AS $$
BEGIN EXECUTE q; RETURN 'none'; EXCEPTION WHEN others THEN RETURN SQLSTATE; END $$;
SELECT set_config('ekmivo.workspace_id','aaaaaaaa-0000-4000-8000-000000000001',false),set_config('ekmivo.environment','live',false);
SELECT pg_temp.ok((SELECT count(*) FROM briofold_providers WHERE kind='bank')=15,'15 bank providers');
CREATE TEMP TABLE bg AS SELECT briofold_gateway_save('aaaaaaaa-0000-4000-8000-000000000001','live',NULL,'{"provider":"bracbank","type":"bank","label":"main"}',NULL) j;
SELECT pg_temp.ok((SELECT j->>'kind'='bank' AND j->'bank'='null' FROM bg),'bank gateway created, no details yet');
-- Not offered before the account is filled in
INSERT INTO payment_intents(id,amount_minor,expires_at) VALUES(md5('bank-int')::uuid,250000,now()+interval '1 hour');
INSERT INTO pg05_checkout_tokens VALUES(md5('bank-tok')||md5('bank-tok2'),'aaaaaaaa-0000-4000-8000-000000000001','live',md5('bank-int')::uuid);
SELECT pg_temp.ok(jsonb_array_length(briofold_checkout_gateways(md5('bank-tok')||md5('bank-tok2'))->'banks')=0,'no details, not offered');
-- Invalid details
SELECT pg_temp.ok(pg_temp.err(format($q$SELECT briofold_gateway_bank_set('aaaaaaaa-0000-4000-8000-000000000001','live',%L,'{"account_name":"Ekmivo","account_number":"12"}')$q$,(SELECT j->>'id' FROM bg)))='P7201','short account number');
SELECT pg_temp.ok(pg_temp.err(format($q$SELECT briofold_gateway_bank_set('aaaaaaaa-0000-4000-8000-000000000001','live',%L,'{"account_name":"Ekmivo","account_number":"1501204567890","iban":"x"}')$q$,(SELECT j->>'id' FROM bg)))='P7201','unknown key');
SELECT pg_temp.ok(pg_temp.err($q$SELECT briofold_gateway_bank_set('aaaaaaaa-0000-4000-8000-000000000001','live',(SELECT gateway_id FROM briofold_gateway_accounts LIMIT 1),'{"account_name":"x","account_number":"12345678"}')$q$)='P7201','a wallet gateway has no bank account');
-- Fill in and offer
SELECT briofold_gateway_bank_set('aaaaaaaa-0000-4000-8000-000000000001','live',(SELECT (j->>'id')::uuid FROM bg),
 '{"account_name":" Ekmivo Ltd ","account_number":"1501204567890","branch":"Gulshan","routing_number":"060261726","swift":"brakbddh"}');
SELECT pg_temp.ok((SELECT b->'bank'->>'bank_name'='BRAC Bank' AND b->'bank'->>'account_name'='Ekmivo Ltd' AND b->'bank'->>'swift'='BRAKBDDH'
  AND b->'lines'->>'payable_minor'='250000' FROM jsonb_array_elements(briofold_checkout_gateways(md5('bank-tok')||md5('bank-tok2'))->'banks') b),'bank shown with details');
-- Charge line, maximum, pause, paid checkout
UPDATE briofold_gateways SET fixed_charge_minor=1000 WHERE id=(SELECT (j->>'id')::uuid FROM bg);
SELECT pg_temp.ok((SELECT b->'lines'->>'payable_minor'='251000' FROM jsonb_array_elements(briofold_checkout_gateways(md5('bank-tok')||md5('bank-tok2'))->'banks') b),'charge line');
UPDATE briofold_gateways SET max_amount_minor=100000 WHERE id=(SELECT (j->>'id')::uuid FROM bg);
SELECT pg_temp.ok(jsonb_array_length(briofold_checkout_gateways(md5('bank-tok')||md5('bank-tok2'))->'banks')=0,'above maximum not offered');
UPDATE briofold_gateways SET max_amount_minor=NULL WHERE id=(SELECT (j->>'id')::uuid FROM bg);
INSERT INTO briofold_payment_proofs(workspace_id,environment,intent_id,state,decided_at) VALUES('aaaaaaaa-0000-4000-8000-000000000001','live',md5('bank-int')::uuid,'approved',now());
SELECT pg_temp.ok(jsonb_array_length(briofold_checkout_gateways(md5('bank-tok')||md5('bank-tok2'))->'banks')=0,'paid checkout shows no bank');
-- Other bank needs a typed name
CREATE TEMP TABLE ob AS SELECT briofold_gateway_save('aaaaaaaa-0000-4000-8000-000000000001','live',NULL,'{"provider":"otherbank","type":"bank"}',NULL) j;
SELECT pg_temp.ok(pg_temp.err(format($q$SELECT briofold_gateway_bank_set('aaaaaaaa-0000-4000-8000-000000000001','live',%L,'{"account_name":"Ekmivo","account_number":"12345678"}')$q$,(SELECT j->>'id' FROM ob)))='P7201','other bank needs its name');
SELECT pg_temp.ok((briofold_gateway_bank_set('aaaaaaaa-0000-4000-8000-000000000001','live',(SELECT (j->>'id')::uuid FROM ob),'{"bank_name":"Sonali Bank","account_name":"Ekmivo","account_number":"12345678"}')->'bank'->>'bank_name')='Sonali Bank','other bank name kept');
SELECT 'bank gateway 0283: all checks passed' AS result;
