-- 0282: Payment automation Phase 7, every MFS provider (flag BRIOFOLD_PAYMENT_GATEWAYS_ENABLED on the API).
-- Apply to BOTH financial realms after 0281. Until now the database accepted only bkash, nagad and rocket as a
-- receiving, attempt or receipt method. This widens those checks to the 13 wallets of the 0272 registry and
-- makes the functions that listed the three read briofold_mfs_methods() instead. Nothing changes for existing
-- rows or for the API while its flag is off (the API still sends only the three).
-- pg05_create_intent keeps its own three-wallet loop (it creates the default bKash/Nagad/Rocket rows).
-- The TrxID check (0277/0278) accepts up to 40 HMACs: one per wallet, as typed and upper-case. Safe to run twice.
BEGIN;
DO $$BEGIN
 IF to_regclass('public.briofold_providers') IS NULL OR to_regclass('public.briofold_proof_refs') IS NULL THEN
  RAISE EXCEPTION '0282 requires 0272 and 0277'; END IF;
END $$;

CREATE OR REPLACE FUNCTION briofold_mfs_methods() RETURNS text[]
LANGUAGE sql IMMUTABLE SET search_path=public,pg_temp AS $$
 SELECT ARRAY['bkash','nagad','rocket','upay','tap','okwallet','cellfin','mcash','ipay','pathaopay','telecash','tallypay','dgepay']
$$;

DO $$
DECLARE t text;
BEGIN
 FOREACH t IN ARRAY ARRAY['financial_receipt_observations','financial_receiving_accounts','payment_attempts'] LOOP
  EXECUTE format('ALTER TABLE %I DROP CONSTRAINT IF EXISTS %I',t,t||'_method_check');
  EXECUTE format('ALTER TABLE %I ADD CONSTRAINT %I CHECK(method IN (''bkash'',''nagad'',''rocket'',''upay'',''tap'',''okwallet'',''cellfin'',''mcash'',''ipay'',''pathaopay'',''telecash'',''tallypay'',''dgepay'',''bank'',''other''))',t,t||'_method_check');
 END LOOP;
END $$;

-- Functions that listed the three wallets: replace the list, checked per function. A function the database
-- does not have (the CI stand-in) is skipped; production has all of them (checked on the copy of live).
DO $$
DECLARE f record; def text; old text:='(''bkash'',''nagad'',''rocket'')'; n integer;
BEGIN
 FOR f IN SELECT * FROM (VALUES ('pg05_lock_payer',1),('pg06_account_add',1),('pg06_lock_route',1),('pg108_recover_phone_receipt',1),
   ('pg10_checkout_view',1),('pg10_lock_route',1),('pg10_public_payment_sources',3),('pg110_public_workspace_accounts',1),
   ('pg61_transaction_lookup',1),('pg98_lock_account',1)) v(name,expected)
 LOOP
  FOR def IN SELECT pg_get_functiondef(p.oid) FROM pg_proc p WHERE p.proname=f.name AND p.pronamespace='public'::regnamespace LOOP
   IF position('briofold_mfs_methods()' IN def)>0 THEN CONTINUE; END IF;
   n:=(length(def)-length(replace(def,old,'')))/length(old);
   IF n<>f.expected THEN RAISE EXCEPTION '0282: % lists the wallets % times, expected %',f.name,n,f.expected; END IF;
   EXECUTE replace(def,old,'(SELECT unnest(briofold_mfs_methods()))');
  END LOOP;
 END LOOP;
END $$;

ALTER TABLE briofold_proof_refs DROP CONSTRAINT IF EXISTS briofold_proof_refs_refs_check;
DO $$BEGIN
 IF NOT EXISTS(SELECT 1 FROM pg_constraint WHERE conname='briofold_proof_refs_refs_card') THEN
  ALTER TABLE briofold_proof_refs ADD CONSTRAINT briofold_proof_refs_refs_card CHECK(cardinality(refs) BETWEEN 1 AND 40);
 END IF;
END $$;
DO $$
DECLARE def text:=pg_get_functiondef('briofold_proof_trx(text,text[])'::regprocedure);
BEGIN
 IF position('NOT BETWEEN 1 AND 40' IN def)=0 THEN
  IF (length(def)-length(replace(def,'NOT BETWEEN 1 AND 12','')))/length('NOT BETWEEN 1 AND 12')<>1 THEN
   RAISE EXCEPTION '0282: briofold_proof_trx is not the expected 0278 version'; END IF;
  EXECUTE replace(def,'NOT BETWEEN 1 AND 12','NOT BETWEEN 1 AND 40');
 END IF;
END $$;

REVOKE ALL ON FUNCTION briofold_mfs_methods() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION briofold_mfs_methods() TO ekmivo_finance_reader;
COMMIT;
