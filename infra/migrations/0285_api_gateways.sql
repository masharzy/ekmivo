-- 0285: Payment automation Phase 11a, API gateways starting with bKash Tokenized Checkout
-- (flag BRIOFOLD_PAYMENT_GATEWAYS_ENABLED). Apply to BOTH financial realms after 0284.
-- The shop enters its bKash merchant credentials; the API keeps them sealed (AES-GCM, key only on the API
-- server; this database never sees them in clear). The customer pays on bKash's own page; the API executes
-- the payment and this database decides: the checkout is confirmed (0271 path, decision 'api_bkash') only when
-- bKash says Completed for exactly the amount this checkout asked, once per bKash payment. Never an
-- SMS-verified payment. Safe to run twice.
BEGIN;
DO $$BEGIN
 IF to_regprocedure('briofold_balance_check(financial_receipt_observations)') IS NULL THEN RAISE EXCEPTION '0285 requires 0284'; END IF;
END $$;

INSERT INTO briofold_providers(code,name,kind,types,logo,legacy_method,position) VALUES
 ('bkash_api','bKash API','api','{api}','bkash',NULL,800)
ON CONFLICT(code) DO UPDATE SET name=EXCLUDED.name,kind=EXCLUDED.kind,types=EXCLUDED.types,logo=EXCLUDED.logo,position=EXCLUDED.position;

CREATE TABLE IF NOT EXISTS briofold_gateway_api(
 gateway_id uuid PRIMARY KEY REFERENCES briofold_gateways(id),
 sealed bytea NOT NULL CHECK(octet_length(sealed) BETWEEN 40 AND 4096),
 sandbox boolean NOT NULL,
 updated_at timestamptz NOT NULL DEFAULT now()
);
REVOKE ALL ON TABLE briofold_gateway_api FROM PUBLIC;

CREATE TABLE IF NOT EXISTS briofold_api_payments(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 workspace_id uuid NOT NULL,
 environment text NOT NULL CHECK(environment IN ('sandbox','live')),
 intent_id uuid NOT NULL,
 gateway_id uuid NOT NULL REFERENCES briofold_gateways(id),
 provider text NOT NULL,
 provider_payment_id text NOT NULL CHECK(provider_payment_id ~ '^[A-Za-z0-9_-]{4,80}$'),
 amount_minor bigint NOT NULL CHECK(amount_minor>0),
 state text NOT NULL DEFAULT 'created' CHECK(state IN ('created','completed','failed')),
 trx_hmac char(64),
 created_at timestamptz NOT NULL DEFAULT now(),
 completed_at timestamptz,
 UNIQUE(provider,provider_payment_id)
);
REVOKE ALL ON TABLE briofold_api_payments FROM PUBLIC;

-- Dashboard: store or clear the sealed credentials of an API gateway.
CREATE OR REPLACE FUNCTION briofold_gateway_api_set(p_workspace uuid,p_environment text,p_id uuid,p_sealed bytea,p_sandbox boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=public,pg_temp AS $$
DECLARE g briofold_gateways;
BEGIN
 IF NOT briofold_gateway_scope(p_workspace,p_environment) THEN RETURN NULL; END IF;
 SELECT * INTO g FROM briofold_gateways WHERE id=p_id AND workspace_id=p_workspace AND environment=p_environment AND deleted_at IS NULL FOR UPDATE;
 IF g.id IS NULL THEN RAISE EXCEPTION 'gateway not found' USING ERRCODE='P7204'; END IF;
 IF NOT EXISTS(SELECT 1 FROM briofold_providers WHERE code=g.provider AND kind='api') THEN RAISE EXCEPTION 'invalid gateway' USING ERRCODE='P7201'; END IF;
 IF p_sealed IS NULL THEN DELETE FROM briofold_gateway_api WHERE gateway_id=g.id;
 ELSE
  BEGIN
   INSERT INTO briofold_gateway_api(gateway_id,sealed,sandbox) VALUES(g.id,p_sealed,COALESCE(p_sandbox,true))
   ON CONFLICT(gateway_id) DO UPDATE SET sealed=EXCLUDED.sealed,sandbox=EXCLUDED.sandbox,updated_at=now();
  EXCEPTION WHEN check_violation THEN RAISE EXCEPTION 'invalid gateway' USING ERRCODE='P7201';
  END;
 END IF;
 UPDATE briofold_gateways SET version=version+1,updated_at=now() WHERE id=g.id RETURNING * INTO g;
 RETURN briofold_gateway_json(g);
END $$;

CREATE OR REPLACE FUNCTION briofold_gateway_api_json(p_gateway uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=public,pg_temp AS $$
 SELECT jsonb_build_object('configured',true,'sandbox',a.sandbox,'updated_at',a.updated_at) FROM briofold_gateway_api a WHERE a.gateway_id=p_gateway
$$;

-- Checkout: the API gateways a checkout offers (active, open, within min/max, credentials set).
CREATE OR REPLACE FUNCTION briofold_checkout_apis(p_workspace uuid,p_environment text,p_amount bigint,p_state text) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=public,pg_temp AS $$
 SELECT CASE WHEN p_state NOT IN ('requires_payer','awaiting_payment') THEN '[]'::jsonb ELSE COALESCE((
  SELECT jsonb_agg(jsonb_build_object('gateway_id',g.id,'provider',g.provider,'display_name',g.display_name,
    'lines',jsonb_build_object('amount_minor',p_amount,
      'discount_minor',GREATEST((q->>'discount_minor')::bigint-(q->>'charge_minor')::bigint,0),
      'charge_minor',GREATEST((q->>'charge_minor')::bigint-(q->>'discount_minor')::bigint,0),
      'payable_minor',(q->>'payable_minor')::bigint)) ORDER BY g.position,g.created_at)
  FROM briofold_gateways g JOIN briofold_providers p ON p.code=g.provider AND p.kind='api'
  JOIN briofold_gateway_api api ON api.gateway_id=g.id
  CROSS JOIN LATERAL briofold_gateway_payable(p_amount,g.fixed_discount_minor,g.percent_discount_bp,g.fixed_charge_minor,g.percent_charge_bp) q
  WHERE g.workspace_id=p_workspace AND g.environment=p_environment AND g.deleted_at IS NULL AND g.status='active'
   AND NOT briofold_gateway_paused(g) AND (g.min_amount_minor IS NULL OR p_amount>=g.min_amount_minor)
   AND (g.max_amount_minor IS NULL OR p_amount<=g.max_amount_minor) AND (q->>'payable_minor')::bigint>=1),'[]'::jsonb) END
$$;

-- API server, customer pressed "Pay with bKash": everything it needs to create the bKash payment.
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
  'sandbox',api.sandbox,'sealed',encode(api.sealed,'base64'));
END $$;

CREATE OR REPLACE FUNCTION briofold_api_payment_start(p_digest text,p_gateway uuid,p_provider_payment text,p_amount bigint) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path=public,pg_temp AS $$
DECLARE c jsonb:=briofold_api_checkout(p_digest,p_gateway);
BEGIN
 IF c IS NULL OR (c->>'payable_minor')::bigint<>p_amount THEN RAISE EXCEPTION 'checkout not payable' USING ERRCODE='P7205'; END IF;
 INSERT INTO briofold_api_payments(workspace_id,environment,intent_id,gateway_id,provider,provider_payment_id,amount_minor)
 VALUES((c->>'workspace_id')::uuid,c->>'environment',(c->>'intent_id')::uuid,p_gateway,c->>'provider',p_provider_payment,p_amount)
 ON CONFLICT(provider,provider_payment_id) DO NOTHING;
END $$;

-- The provider's answer after execute. Completed + exact amount + not yet paid -> checkout confirmed.
CREATE OR REPLACE FUNCTION briofold_api_payment_finish(p_provider text,p_provider_payment text,p_status text,p_amount bigint,p_trx_hmac text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=public,pg_temp AS $$
DECLARE ap briofold_api_payments; st text;
BEGIN
 SELECT * INTO ap FROM briofold_api_payments WHERE provider=p_provider AND provider_payment_id=p_provider_payment FOR UPDATE;
 IF ap.id IS NULL THEN RAISE EXCEPTION 'payment not found' USING ERRCODE='P7204'; END IF;
 IF ap.state='completed' THEN RETURN jsonb_build_object('result','completed','intent_id',ap.intent_id); END IF;
 IF p_status<>'Completed' OR p_amount IS DISTINCT FROM ap.amount_minor OR (p_trx_hmac IS NOT NULL AND p_trx_hmac !~ '^[a-f0-9]{64}$') THEN
  UPDATE briofold_api_payments SET state='failed',completed_at=now() WHERE id=ap.id;
  RETURN jsonb_build_object('result','failed','intent_id',ap.intent_id);
 END IF;
 PERFORM 1 FROM payment_intents WHERE workspace_id=ap.workspace_id AND environment=ap.environment AND id=ap.intent_id FOR UPDATE;
 st:=pg05_intent_state(ap.workspace_id,ap.environment,ap.intent_id);
 UPDATE briofold_api_payments SET state='completed',trx_hmac=p_trx_hmac,completed_at=now() WHERE id=ap.id;
 IF st IN ('completed','cancelled') OR EXISTS(SELECT 1 FROM briofold_payment_proofs WHERE workspace_id=ap.workspace_id
   AND environment=ap.environment AND intent_id=ap.intent_id AND state IN ('approved','auto_verified')) THEN
  -- Paid twice (or after cancel): kept as completed for the shop's records, the checkout is not touched.
  RETURN jsonb_build_object('result','duplicate','intent_id',ap.intent_id);
 END IF;
 INSERT INTO briofold_payment_proofs(workspace_id,environment,intent_id,state,decided_at,decision_reason,seen_at)
 VALUES(ap.workspace_id,ap.environment,ap.intent_id,'approved',now(),'api_'||ap.provider,now())
 ON CONFLICT(workspace_id,environment,intent_id) DO UPDATE SET state='approved',decided_at=now(),
  decision_reason='api_'||ap.provider,seen_at=COALESCE(briofold_payment_proofs.seen_at,now()),updated_at=now();
 RETURN jsonb_build_object('result','completed','intent_id',ap.intent_id);
END $$;

-- gateway_json (0284) gains 'api'; checkout data (0283) gains 'apis'.
DO $$
DECLARE def text;
BEGIN
 def:=pg_get_functiondef('briofold_gateway_json(briofold_gateways)'::regprocedure);
 IF position('briofold_gateway_api_json' IN def)=0 THEN
  IF position('''bank'',briofold_gateway_bank_json(g.id),' IN def)=0 THEN RAISE EXCEPTION '0285: gateway_json is not the 0283 version'; END IF;
  EXECUTE replace(def,'''bank'',briofold_gateway_bank_json(g.id),','''bank'',briofold_gateway_bank_json(g.id),''api'',briofold_gateway_api_json(g.id),');
 END IF;
 def:=pg_get_functiondef('briofold_checkout_gateways(text)'::regprocedure);
 IF position('''apis''' IN def)=0 THEN
  IF position('''banks'',briofold_checkout_banks(' IN def)=0 THEN RAISE EXCEPTION '0285: checkout_gateways is not the 0283 version'; END IF;
  EXECUTE replace(def,'''banks'',briofold_checkout_banks(','''apis'',briofold_checkout_apis(t.workspace_id,t.environment,i.amount_minor,pg05_intent_state(t.workspace_id,t.environment,t.intent_id)),''banks'',briofold_checkout_banks(');
 END IF;
END $$;

REVOKE ALL ON FUNCTION briofold_gateway_api_set(uuid,text,uuid,bytea,boolean),briofold_gateway_api_json(uuid),
 briofold_checkout_apis(uuid,text,bigint,text),briofold_api_checkout(text,uuid),briofold_api_payment_start(text,uuid,text,bigint),
 briofold_api_payment_finish(text,text,text,bigint,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION briofold_gateway_api_set(uuid,text,uuid,bytea,boolean),briofold_api_checkout(text,uuid),
 briofold_api_payment_start(text,uuid,text,bigint),briofold_api_payment_finish(text,text,text,bigint,text) TO ekmivo_finance_reader;
COMMIT;
