-- 0291: Payment automation Phase 11g, Cryptomus (crypto invoices priced in USD at the shop's own rate),
-- flag BRIOFOLD_PAYMENT_GATEWAYS_ENABLED. Apply to BOTH financial realms after 0290. Same rule as 0290:
-- paid only when Cryptomus reports paid/paid_over for exactly the USD invoice amount, once. Safe to run twice.
BEGIN;
DO $$BEGIN
 IF to_regprocedure('briofold_gateway_api_rate_set(uuid,text,uuid,bigint)') IS NULL THEN RAISE EXCEPTION '0291 requires 0290'; END IF;
END $$;
INSERT INTO briofold_providers(code,name,kind,types,logo,legacy_method,position) VALUES
 ('cryptomus_api','Cryptomus','api','{api}','',NULL,850)
ON CONFLICT(code) DO UPDATE SET name=EXCLUDED.name,kind=EXCLUDED.kind,types=EXCLUDED.types,logo=EXCLUDED.logo,position=EXCLUDED.position;
CREATE OR REPLACE FUNCTION briofold_foreign_currency(p_provider text,OUT currency text,OUT decimals integer)
LANGUAGE sql IMMUTABLE SET search_path=public,pg_temp AS $$
 SELECT c,d FROM (VALUES('binance_pay','USD',2),('bybit_pay','USD',2),('paypal_personal','USD',2),('usdt','USD',2),('usdc','USD',2),
  ('btc','BTC',8),('eth','ETH',8),('vodafone_cash','EGP',2),('stripe_api','USD',2),('paypal_api','USD',2),('cryptomus_api','USD',2)) v(p,c,d) WHERE p=p_provider
$$;
COMMIT;
