-- Financial databases (sandbox and live). Owner decision 2026-11-29: fix which
-- receiving number an SMS forwarded by a phone is put on.
--
-- A forwarding phone sends every SMS of the shop and does not say which SIM it
-- arrived on (pg06_devices, the phone-to-number link, is empty in production).
-- pg06_phone_candidate picks the number of the one checkout the SMS fits; when
-- none fits exactly it took the shop's first number of that method (lowest id).
-- With two bKash numbers that can be the wrong one, and then the matcher never
-- finds the customer's checkout (seen twice on the copy of live, 2026-11-26).
--
-- New order (the first rule that gives exactly one number wins):
--  1. a checkout of this payer whose amount fits (exact or within tolerance) - unchanged
--  2. NEW: checkouts of this payer and method in their time window, any amount,
--     all on one number (short or extra money then reaches the shop's Pending list)
--  3. NEW: the number of this payer's latest checkout of this method in the last 24 hours
--  4. NEW (same result as before when true): the shop's only active number of this method
--  5. unchanged fallback: the shop's first active number of this method
-- Nothing is ever paid by this function; it only chooses the number the matcher
-- then checks with its own exact rules.
--
-- Replaced only if it is exactly the 0275 version (md5). Safe to run twice.
BEGIN;
DO $$BEGIN
 IF position('0276 attribution' IN pg_get_functiondef('pg06_phone_candidate(uuid,text,text,bigint,timestamptz,text)'::regprocedure))=0
  AND md5(pg_get_functiondef('pg06_phone_candidate(uuid,text,text,bigint,timestamptz,text)'::regprocedure))<>'4922868ce0fad5dcca8b9fe4375ad446' THEN
  RAISE EXCEPTION '0276: pg06_phone_candidate is not the 0275 version';
 END IF;
END $$;

CREATE OR REPLACE FUNCTION public.pg06_phone_candidate(p_phone uuid, p_method text, p_payer text, p_amount bigint, p_time timestamp with time zone, p_precision text)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
  -- 0275 tolerance
  -- 0276 attribution
  WITH shop AS (
    SELECT phone.workspace_id,phone.environment FROM pg06_phones phone
    JOIN financial_workspace_registry registry ON registry.workspace_id=phone.workspace_id AND registry.environment=phone.environment
    WHERE phone.id=p_phone AND phone.revoked_at IS NULL AND phone.public_key IS NOT NULL
      AND registry.status='active' AND p_precision IN ('minute','second')),
  mine AS (
    SELECT a.* FROM payment_attempts a JOIN shop s ON s.workspace_id=a.workspace_id AND s.environment=a.environment
    WHERE a.method=p_method AND a.payer_hmac=p_payer AND a.currency='BDT'),
  in_window AS (
    SELECT * FROM mine a WHERE p_time>=briofold_sms_window_start(a.window_start,p_precision) AND p_time<a.window_end)
  SELECT COALESCE(
    (SELECT CASE WHEN count(*)=1 THEN min(a.receiving_account_id::text) END FROM in_window a
     WHERE p_amount>=a.amount_minor AND (a.over_tolerance_minor IS NULL OR p_amount<=a.amount_minor+a.over_tolerance_minor)),
    (SELECT CASE WHEN count(DISTINCT a.receiving_account_id)=1 THEN min(a.receiving_account_id::text) END FROM in_window a),
    (SELECT a.receiving_account_id::text FROM mine a
     WHERE a.issued_at>p_time-interval '24 hours' AND a.issued_at<=p_time+interval '5 minutes'
     ORDER BY a.issued_at DESC,a.id LIMIT 1),
    (SELECT min(ra.id::text) FROM shop s
     JOIN financial_receiving_accounts ra ON ra.workspace_id=s.workspace_id AND ra.environment=s.environment
     JOIN pg06_account_configuration cfg ON cfg.account_id=ra.id AND cfg.disabled_at IS NULL AND cfg.deleted_at IS NULL
     WHERE ra.method=p_method AND p_amount>0
     HAVING count(*)=1),
    (SELECT min(ra.id::text) FROM shop s
     JOIN financial_receiving_accounts ra ON ra.workspace_id=s.workspace_id AND ra.environment=s.environment
     JOIN pg06_account_configuration cfg ON cfg.account_id=ra.id AND cfg.disabled_at IS NULL
     WHERE ra.method=p_method AND p_amount>0)
  )
$function$;
COMMIT;
