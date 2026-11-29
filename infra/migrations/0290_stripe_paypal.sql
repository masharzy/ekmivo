-- 0290: Payment automation Phase 11f, Stripe and PayPal (API gateways that charge in a foreign currency),
-- flag BRIOFOLD_PAYMENT_GATEWAYS_ENABLED. Apply to BOTH financial realms after 0289.
-- Owner decision 2026-11-29: the shop sets its own rate. The customer pays the USD amount computed here
-- (always rounded up); the database confirms the checkout only when Stripe/PayPal report the payment
-- completed in exactly that currency and amount, once. The order is paid at its own Taka amount.
-- Existing Taka API payments (bKash, Nagad, SSLCommerz, PayStation) keep their rule unchanged. Safe to run twice.
BEGIN;
DO $$BEGIN
 IF to_regprocedure('briofold_foreign_amount(bigint,bigint,integer)') IS NULL THEN RAISE EXCEPTION '0290 requires 0289'; END IF;
END $$;

INSERT INTO briofold_providers(code,name,kind,types,logo,legacy_method,position) VALUES
 ('stripe_api','Stripe','api','{api}','',NULL,840),
 ('paypal_api','PayPal','api','{api}','',NULL,845)
ON CONFLICT(code) DO UPDATE SET name=EXCLUDED.name,kind=EXCLUDED.kind,types=EXCLUDED.types,logo=EXCLUDED.logo,position=EXCLUDED.position;

CREATE OR REPLACE FUNCTION briofold_foreign_currency(p_provider text,OUT currency text,OUT decimals integer)
LANGUAGE sql IMMUTABLE SET search_path=public,pg_temp AS $$
 SELECT c,d FROM (VALUES('binance_pay','USD',2),('bybit_pay','USD',2),('paypal_personal','USD',2),('usdt','USD',2),('usdc','USD',2),
  ('btc','BTC',8),('eth','ETH',8),('vodafone_cash','EGP',2),('stripe_api','USD',2),('paypal_api','USD',2)) v(p,c,d) WHERE p=p_provider
$$;

CREATE TABLE IF NOT EXISTS briofold_gateway_api_rate(
 gateway_id uuid PRIMARY KEY REFERENCES briofold_gateways(id),
 rate_minor bigint NOT NULL CHECK(rate_minor BETWEEN 1 AND 100000000000000),
 updated_at timestamptz NOT NULL DEFAULT now()
);
REVOKE ALL ON TABLE briofold_gateway_api_rate FROM PUBLIC;

ALTER TABLE briofold_api_payments ADD COLUMN IF NOT EXISTS currency text NOT NULL DEFAULT 'BDT' CHECK(currency ~ '^[A-Z]{3}$');
ALTER TABLE briofold_api_payments ADD COLUMN IF NOT EXISTS provider_amount bigint CHECK(provider_amount>0);

CREATE OR REPLACE FUNCTION briofold_gateway_api_rate_set(p_workspace uuid,p_environment text,p_id uuid,p_rate bigint) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=public,pg_temp AS $$
DECLARE g briofold_gateways;
BEGIN
 IF NOT briofold_gateway_scope(p_workspace,p_environment) THEN RETURN NULL; END IF;
 SELECT * INTO g FROM briofold_gateways WHERE id=p_id AND workspace_id=p_workspace AND environment=p_environment AND deleted_at IS NULL FOR UPDATE;
 IF g.id IS NULL THEN RAISE EXCEPTION 'gateway not found' USING ERRCODE='P7204'; END IF;
 IF NOT EXISTS(SELECT 1 FROM briofold_providers WHERE code=g.provider AND kind='api') OR (SELECT currency FROM briofold_foreign_currency(g.provider)) IS NULL
   OR p_rate IS NULL OR p_rate<1 OR p_rate>100000000000000 THEN RAISE EXCEPTION 'invalid gateway' USING ERRCODE='P7201'; END IF;
 INSERT INTO briofold_gateway_api_rate(gateway_id,rate_minor) VALUES(g.id,p_rate)
 ON CONFLICT(gateway_id) DO UPDATE SET rate_minor=EXCLUDED.rate_minor,updated_at=now();
 UPDATE briofold_gateways SET version=version+1,updated_at=now() WHERE id=g.id RETURNING * INTO g;
 RETURN briofold_gateway_json(g);
END $$;

CREATE OR REPLACE FUNCTION briofold_gateway_api_json(p_gateway uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=public,pg_temp AS $$
 SELECT CASE WHEN a.gateway_id IS NULL AND r.gateway_id IS NULL THEN NULL ELSE jsonb_build_object('configured',a.gateway_id IS NOT NULL,
  'sandbox',a.sandbox,'updated_at',a.updated_at,'currency',c.currency,'rate_minor',r.rate_minor) END
 FROM briofold_gateways g LEFT JOIN briofold_gateway_api a ON a.gateway_id=g.id LEFT JOIN briofold_gateway_api_rate r ON r.gateway_id=g.id
 LEFT JOIN briofold_foreign_currency(g.provider) c ON true
 WHERE g.id=p_gateway
$$;

-- API gateways a checkout offers. Taka providers as in 0285; foreign-currency providers also need a rate,
-- and carry the amount the customer pays in that currency.
CREATE OR REPLACE FUNCTION briofold_checkout_apis(p_workspace uuid,p_environment text,p_amount bigint,p_state text) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=public,pg_temp AS $$
 SELECT CASE WHEN p_state NOT IN ('requires_payer','awaiting_payment') THEN '[]'::jsonb ELSE COALESCE((
  SELECT jsonb_agg(jsonb_build_object('gateway_id',g.id,'provider',g.provider,'display_name',g.display_name,
    'currency',COALESCE(c.currency,'BDT'),
    'provider_amount',CASE WHEN c.currency IS NULL THEN (q->>'payable_minor')::bigint ELSE briofold_foreign_amount((q->>'payable_minor')::bigint,r.rate_minor,c.decimals) END,
    'lines',jsonb_build_object('amount_minor',p_amount,
      'discount_minor',GREATEST((q->>'discount_minor')::bigint-(q->>'charge_minor')::bigint,0),
      'charge_minor',GREATEST((q->>'charge_minor')::bigint-(q->>'discount_minor')::bigint,0),
      'payable_minor',(q->>'payable_minor')::bigint)) ORDER BY g.position,g.created_at)
  FROM briofold_gateways g JOIN briofold_providers p ON p.code=g.provider AND p.kind='api'
  JOIN briofold_gateway_api api ON api.gateway_id=g.id
  LEFT JOIN briofold_foreign_currency(g.provider) c ON true
  LEFT JOIN briofold_gateway_api_rate r ON r.gateway_id=g.id
  CROSS JOIN LATERAL briofold_gateway_payable(p_amount,g.fixed_discount_minor,g.percent_discount_bp,g.fixed_charge_minor,g.percent_charge_bp) q
  WHERE g.workspace_id=p_workspace AND g.environment=p_environment AND g.deleted_at IS NULL AND g.status='active'
   AND (c.currency IS NULL OR r.rate_minor IS NOT NULL)
   AND NOT briofold_gateway_paused(g) AND (g.min_amount_minor IS NULL OR p_amount>=g.min_amount_minor)
   AND (g.max_amount_minor IS NULL OR p_amount<=g.max_amount_minor) AND (q->>'payable_minor')::bigint>=1),'[]'::jsonb) END
$$;

CREATE OR REPLACE FUNCTION briofold_api_checkout(p_digest text,p_gateway uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=public,pg_temp AS $$
DECLARE t pg05_checkout_tokens; i payment_intents; item jsonb; api briofold_gateway_api;
BEGIN
 t:=briofold_proof_checkout(p_digest);
 IF t.intent_id IS NULL THEN RETURN NULL; END IF;
 SELECT * INTO i FROM payment_intents WHERE workspace_id=t.workspace_id AND environment=t.environment AND id=t.intent_id;
 SELECT x INTO item FROM jsonb_array_elements(briofold_checkout_apis(t.workspace_id,t.environment,i.amount_minor,
   pg05_intent_state(t.workspace_id,t.environment,t.intent_id))) x WHERE x->>'gateway_id'=p_gateway::text;
 IF item IS NULL THEN RETURN NULL; END IF;
 SELECT * INTO api FROM briofold_gateway_api WHERE gateway_id=p_gateway;
 RETURN jsonb_build_object('workspace_id',t.workspace_id,'environment',t.environment,'intent_id',t.intent_id,
  'reference',i.merchant_reference,'provider',item->>'provider','payable_minor',(item->'lines'->>'payable_minor')::bigint,
  'currency',item->>'currency','provider_amount',(item->>'provider_amount')::bigint,
  'sandbox',api.sandbox,'sealed',encode(api.sealed,'base64'));
END $$;

CREATE OR REPLACE FUNCTION briofold_api_payment_start(p_digest text,p_gateway uuid,p_provider_payment text,p_amount bigint) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path=public,pg_temp AS $$
DECLARE c jsonb:=briofold_api_checkout(p_digest,p_gateway);
BEGIN
 IF c IS NULL OR (c->>'payable_minor')::bigint<>p_amount THEN RAISE EXCEPTION 'checkout not payable' USING ERRCODE='P7205'; END IF;
 INSERT INTO briofold_api_payments(workspace_id,environment,intent_id,gateway_id,provider,provider_payment_id,amount_minor,currency,provider_amount)
 VALUES((c->>'workspace_id')::uuid,c->>'environment',(c->>'intent_id')::uuid,p_gateway,c->>'provider',p_provider_payment,p_amount,
  c->>'currency',(c->>'provider_amount')::bigint)
 ON CONFLICT(provider,provider_payment_id) DO NOTHING;
END $$;

-- The provider's answer, in the payment's own currency. Completed + same currency + exact amount -> paid.
CREATE OR REPLACE FUNCTION briofold_api_payment_finish(p_provider text,p_provider_payment text,p_status text,p_amount bigint,p_currency text,p_trx_hmac text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=public,pg_temp AS $$
DECLARE ap briofold_api_payments; st text;
BEGIN
 SELECT * INTO ap FROM briofold_api_payments WHERE provider=p_provider AND provider_payment_id=p_provider_payment FOR UPDATE;
 IF ap.id IS NULL THEN RAISE EXCEPTION 'payment not found' USING ERRCODE='P7204'; END IF;
 IF ap.state='completed' THEN RETURN jsonb_build_object('result','completed','intent_id',ap.intent_id); END IF;
 IF p_status<>'Completed' OR p_currency IS DISTINCT FROM ap.currency OR p_amount IS DISTINCT FROM COALESCE(ap.provider_amount,ap.amount_minor)
   OR (p_trx_hmac IS NOT NULL AND p_trx_hmac !~ '^[a-f0-9]{64}$') THEN
  UPDATE briofold_api_payments SET state='failed',completed_at=now() WHERE id=ap.id;
  RETURN jsonb_build_object('result','failed','intent_id',ap.intent_id);
 END IF;
 PERFORM 1 FROM payment_intents WHERE workspace_id=ap.workspace_id AND environment=ap.environment AND id=ap.intent_id FOR UPDATE;
 st:=pg05_intent_state(ap.workspace_id,ap.environment,ap.intent_id);
 UPDATE briofold_api_payments SET state='completed',trx_hmac=p_trx_hmac,completed_at=now() WHERE id=ap.id;
 IF st IN ('completed','cancelled') OR EXISTS(SELECT 1 FROM briofold_payment_proofs WHERE workspace_id=ap.workspace_id
   AND environment=ap.environment AND intent_id=ap.intent_id AND state IN ('approved','auto_verified')) THEN
  RETURN jsonb_build_object('result','duplicate','intent_id',ap.intent_id);
 END IF;
 INSERT INTO briofold_payment_proofs(workspace_id,environment,intent_id,state,decided_at,decision_reason,seen_at)
 VALUES(ap.workspace_id,ap.environment,ap.intent_id,'approved',now(),'api_'||ap.provider,now())
 ON CONFLICT(workspace_id,environment,intent_id) DO UPDATE SET state='approved',decided_at=now(),
  decision_reason='api_'||ap.provider,seen_at=COALESCE(briofold_payment_proofs.seen_at,now()),updated_at=now();
 RETURN jsonb_build_object('result','completed','intent_id',ap.intent_id);
END $$;

-- The 0285 form (Taka providers) answers in Taka.
CREATE OR REPLACE FUNCTION briofold_api_payment_finish(p_provider text,p_provider_payment text,p_status text,p_amount bigint,p_trx_hmac text)
RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path=public,pg_temp AS $$
 SELECT briofold_api_payment_finish(p_provider,p_provider_payment,p_status,p_amount,'BDT',p_trx_hmac)
$$;

REVOKE ALL ON FUNCTION briofold_gateway_api_rate_set(uuid,text,uuid,bigint),briofold_api_payment_finish(text,text,text,bigint,text,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION briofold_gateway_api_rate_set(uuid,text,uuid,bigint),briofold_api_payment_finish(text,text,text,bigint,text,text) TO ekmivo_finance_reader;
COMMIT;
