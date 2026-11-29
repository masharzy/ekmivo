-- 0289: Payment automation Phase 11e, foreign-currency and crypto gateways paid by hand
-- (flag BRIOFOLD_PAYMENT_GATEWAYS_ENABLED). Apply to BOTH financial realms after 0288.
-- Owner decision 2026-11-29: the shop sets its own rate (Tk for 1 unit of the currency) on each gateway.
-- The customer sees the amount in that currency (always rounded up, never less than the Taka payable),
-- sends it to the shop's Binance Pay ID / wallet address / PayPal, and uploads the receipt; the shop
-- confirms it in Receipts (0271 path) and the order is paid at its own Taka amount. Nothing here decides
-- money automatically. Safe to run twice.
BEGIN;
DO $$BEGIN
 IF NOT EXISTS(SELECT 1 FROM briofold_providers WHERE code='paystation_api') THEN RAISE EXCEPTION '0289 requires 0288'; END IF;
END $$;

INSERT INTO briofold_providers(code,name,kind,types,logo,legacy_method,position) VALUES
 ('binance_pay','Binance Pay','other','{personal}','',NULL,900),
 ('bybit_pay','Bybit Pay','other','{personal}','',NULL,905),
 ('paypal_personal','PayPal (Personal)','other','{personal}','',NULL,910),
 ('usdt','USDT','other','{personal}','',NULL,915),
 ('usdc','USDC','other','{personal}','',NULL,920),
 ('btc','Bitcoin','other','{personal}','',NULL,925),
 ('eth','Ethereum','other','{personal}','',NULL,930),
 ('vodafone_cash','Vodafone Cash','other','{personal}','',NULL,935)
ON CONFLICT(code) DO UPDATE SET name=EXCLUDED.name,kind=EXCLUDED.kind,types=EXCLUDED.types,logo=EXCLUDED.logo,position=EXCLUDED.position;

-- Currency and shown decimals of each foreign provider (fixed by the provider, not by the shop).
CREATE OR REPLACE FUNCTION briofold_foreign_currency(p_provider text,OUT currency text,OUT decimals integer)
LANGUAGE sql IMMUTABLE SET search_path=public,pg_temp AS $$
 SELECT c,d FROM (VALUES('binance_pay','USD',2),('bybit_pay','USD',2),('paypal_personal','USD',2),('usdt','USD',2),('usdc','USD',2),
  ('btc','BTC',8),('eth','ETH',8),('vodafone_cash','EGP',2)) v(p,c,d) WHERE p=p_provider
$$;

CREATE TABLE IF NOT EXISTS briofold_gateway_foreign(
 gateway_id uuid PRIMARY KEY REFERENCES briofold_gateways(id),
 -- paisa for one whole unit of the currency (1 USD = 122.50 Tk -> 12250)
 rate_minor bigint NOT NULL CHECK(rate_minor BETWEEN 1 AND 100000000000000),
 account_id text NOT NULL CHECK(length(btrim(account_id)) BETWEEN 3 AND 120 AND account_id !~ '[[:cntrl:]]'),
 network text NOT NULL DEFAULT '' CHECK(network ~ '^[A-Za-z0-9 ()-]{0,30}$'),
 note text NOT NULL DEFAULT '' CHECK(length(note)<=300 AND note !~ '[[:cntrl:]]'),
 updated_at timestamptz NOT NULL DEFAULT now()
);
REVOKE ALL ON TABLE briofold_gateway_foreign FROM PUBLIC;

-- Amount in the smallest shown unit of the currency, rounded up so the shop never gets less.
CREATE OR REPLACE FUNCTION briofold_foreign_amount(p_payable bigint,p_rate bigint,p_decimals integer) RETURNS bigint
LANGUAGE sql IMMUTABLE SET search_path=public,pg_temp AS $$
 SELECT ceil(p_payable::numeric*(10::numeric^p_decimals)/p_rate)::bigint
$$;

CREATE OR REPLACE FUNCTION briofold_gateway_foreign_json(p_gateway uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=public,pg_temp AS $$
 SELECT jsonb_build_object('currency',c.currency,'decimals',c.decimals,'rate_minor',f.rate_minor,'account_id',f.account_id,
  'network',f.network,'note',f.note,'updated_at',f.updated_at)
 FROM briofold_gateway_foreign f JOIN briofold_gateways g ON g.id=f.gateway_id CROSS JOIN LATERAL briofold_foreign_currency(g.provider) c
 WHERE f.gateway_id=p_gateway
$$;

CREATE OR REPLACE FUNCTION briofold_gateway_foreign_set(p_workspace uuid,p_environment text,p_id uuid,p_body jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=public,pg_temp AS $$
DECLARE g briofold_gateways; rate bigint;
BEGIN
 IF NOT briofold_gateway_scope(p_workspace,p_environment) THEN RETURN NULL; END IF;
 SELECT * INTO g FROM briofold_gateways WHERE id=p_id AND workspace_id=p_workspace AND environment=p_environment AND deleted_at IS NULL FOR UPDATE;
 IF g.id IS NULL THEN RAISE EXCEPTION 'gateway not found' USING ERRCODE='P7204'; END IF;
 IF (SELECT currency FROM briofold_foreign_currency(g.provider)) IS NULL OR jsonb_typeof(p_body)<>'object'
   OR EXISTS(SELECT 1 FROM jsonb_object_keys(p_body) k WHERE k NOT IN ('rate_minor','account_id','network','note'))
   OR jsonb_typeof(p_body->'rate_minor')<>'number' OR (p_body->>'rate_minor') !~ '^[0-9]{1,15}$' THEN
  RAISE EXCEPTION 'invalid gateway' USING ERRCODE='P7201'; END IF;
 rate:=(p_body->>'rate_minor')::bigint;
 BEGIN
  INSERT INTO briofold_gateway_foreign(gateway_id,rate_minor,account_id,network,note)
  VALUES(g.id,rate,btrim(COALESCE(p_body->>'account_id','')),btrim(COALESCE(p_body->>'network','')),btrim(COALESCE(p_body->>'note','')))
  ON CONFLICT(gateway_id) DO UPDATE SET rate_minor=EXCLUDED.rate_minor,account_id=EXCLUDED.account_id,network=EXCLUDED.network,
   note=EXCLUDED.note,updated_at=now();
 EXCEPTION WHEN check_violation THEN RAISE EXCEPTION 'invalid gateway' USING ERRCODE='P7201';
 END;
 UPDATE briofold_gateways SET version=version+1,updated_at=now() WHERE id=g.id RETURNING * INTO g;
 RETURN briofold_gateway_json(g);
END $$;

-- Foreign gateways a checkout offers (active, open, within min/max, account and rate set).
CREATE OR REPLACE FUNCTION briofold_checkout_foreign(p_workspace uuid,p_environment text,p_amount bigint,p_state text) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=public,pg_temp AS $$
 SELECT CASE WHEN p_state NOT IN ('requires_payer','awaiting_payment') THEN '[]'::jsonb ELSE COALESCE((
  SELECT jsonb_agg(jsonb_build_object('gateway_id',g.id,'provider',g.provider,'display_name',g.display_name,'has_qr',g.qr_object_key IS NOT NULL,
    'currency',c.currency,'decimals',c.decimals,'rate_minor',f.rate_minor,
    'foreign_minor',briofold_foreign_amount((q->>'payable_minor')::bigint,f.rate_minor,c.decimals),
    'account',jsonb_build_object('account_id',f.account_id,'network',f.network,'note',f.note),
    'lines',jsonb_build_object('amount_minor',p_amount,
      'discount_minor',GREATEST((q->>'discount_minor')::bigint-(q->>'charge_minor')::bigint,0),
      'charge_minor',GREATEST((q->>'charge_minor')::bigint-(q->>'discount_minor')::bigint,0),
      'payable_minor',(q->>'payable_minor')::bigint)) ORDER BY g.position,g.created_at)
  FROM briofold_gateways g JOIN briofold_gateway_foreign f ON f.gateway_id=g.id
  CROSS JOIN LATERAL briofold_foreign_currency(g.provider) c
  CROSS JOIN LATERAL briofold_gateway_payable(p_amount,g.fixed_discount_minor,g.percent_discount_bp,g.fixed_charge_minor,g.percent_charge_bp) q
  WHERE g.workspace_id=p_workspace AND g.environment=p_environment AND g.deleted_at IS NULL AND g.status='active' AND c.currency IS NOT NULL
   AND NOT briofold_gateway_paused(g) AND (g.min_amount_minor IS NULL OR p_amount>=g.min_amount_minor)
   AND (g.max_amount_minor IS NULL OR p_amount<=g.max_amount_minor) AND (q->>'payable_minor')::bigint>=1),'[]'::jsonb) END
$$;

-- gateway_json (0285) gains 'foreign'; checkout data (0285) gains 'foreign'.
DO $$
DECLARE def text;
BEGIN
 def:=pg_get_functiondef('briofold_gateway_json(briofold_gateways)'::regprocedure);
 IF position('briofold_gateway_foreign_json' IN def)=0 THEN
  IF position('''api'',briofold_gateway_api_json(g.id),' IN def)=0 THEN RAISE EXCEPTION '0289: gateway_json is not the 0285 version'; END IF;
  EXECUTE replace(def,'''api'',briofold_gateway_api_json(g.id),','''api'',briofold_gateway_api_json(g.id),''foreign'',briofold_gateway_foreign_json(g.id),');
 END IF;
 def:=pg_get_functiondef('briofold_checkout_gateways(text)'::regprocedure);
 IF position('''foreign''' IN def)=0 THEN
  IF position('''apis'',briofold_checkout_apis(' IN def)=0 THEN RAISE EXCEPTION '0289: checkout_gateways is not the 0285 version'; END IF;
  EXECUTE replace(def,'''apis'',briofold_checkout_apis(','''foreign'',briofold_checkout_foreign(t.workspace_id,t.environment,i.amount_minor,pg05_intent_state(t.workspace_id,t.environment,t.intent_id)),''apis'',briofold_checkout_apis(');
 END IF;
END $$;

REVOKE ALL ON FUNCTION briofold_gateway_foreign_json(uuid),briofold_gateway_foreign_set(uuid,text,uuid,jsonb),
 briofold_checkout_foreign(uuid,text,bigint,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION briofold_gateway_foreign_set(uuid,text,uuid,jsonb) TO ekmivo_finance_reader;
COMMIT;
