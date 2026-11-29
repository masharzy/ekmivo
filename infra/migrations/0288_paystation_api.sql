-- 0288: Payment automation Phase 11d, PayStation (aggregator: cards, wallets and banks on one hosted page),
-- flag BRIOFOLD_PAYMENT_GATEWAYS_ENABLED. Apply to BOTH financial realms after 0287. Same money rule as 0285:
-- the checkout is confirmed only when PayStation's status for our invoice is success for exactly the amount
-- this checkout asked, once. The shop pays PayStation's charge (pay_with_charge 0). Safe to run twice.
BEGIN;
DO $$BEGIN
 IF NOT EXISTS(SELECT 1 FROM briofold_providers WHERE code='sslcommerz_api') THEN RAISE EXCEPTION '0288 requires 0287'; END IF;
END $$;
INSERT INTO briofold_providers(code,name,kind,types,logo,legacy_method,position) VALUES
 ('paystation_api','PayStation','api','{api}','',NULL,830)
ON CONFLICT(code) DO UPDATE SET name=EXCLUDED.name,kind=EXCLUDED.kind,types=EXCLUDED.types,logo=EXCLUDED.logo,position=EXCLUDED.position;
COMMIT;
