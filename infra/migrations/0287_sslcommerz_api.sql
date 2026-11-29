-- 0287: Payment automation Phase 11c, SSLCommerz (aggregator: cards, banks and wallets on one hosted page),
-- flag BRIOFOLD_PAYMENT_GATEWAYS_ENABLED. Apply to BOTH financial realms after 0286. Same money rule as 0285:
-- the checkout is confirmed only when SSLCommerz validates the payment (VALID/VALIDATED, BDT, not risk-flagged)
-- for exactly the amount this checkout asked, once. Safe to run twice.
BEGIN;
DO $$BEGIN
 IF to_regprocedure('briofold_gateway_api_provider(uuid,text,uuid)') IS NULL THEN RAISE EXCEPTION '0287 requires 0286'; END IF;
END $$;
INSERT INTO briofold_providers(code,name,kind,types,logo,legacy_method,position) VALUES
 ('sslcommerz_api','SSLCommerz','api','{api}','',NULL,820)
ON CONFLICT(code) DO UPDATE SET name=EXCLUDED.name,kind=EXCLUDED.kind,types=EXCLUDED.types,logo=EXCLUDED.logo,position=EXCLUDED.position;
COMMIT;
