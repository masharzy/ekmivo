-- 0281: Payment automation Phase 6c, QR code per gateway (flag BRIOFOLD_PAYMENT_GATEWAYS_ENABLED).
-- Apply to BOTH financial realms after 0280. The shop uploads its wallet QR for a gateway; the checkout shows
-- it once the customer has picked a number of that gateway. The image is re-encoded by the API (PNG, at most
-- 512 KB) and kept here until object storage exists; qr_object_key (0272) names it. Safe to run twice.
BEGIN;
DO $$BEGIN
 IF to_regprocedure('briofold_checkout_gateways(text)') IS NULL THEN RAISE EXCEPTION '0281 requires 0279'; END IF;
END $$;
CREATE TABLE IF NOT EXISTS briofold_gateway_qr(
 gateway_id uuid PRIMARY KEY REFERENCES briofold_gateways(id),
 png bytea NOT NULL CHECK(octet_length(png) BETWEEN 67 AND 524288 AND substring(png from 1 for 8)='\x89504e470d0a1a0a'::bytea),
 updated_at timestamptz NOT NULL DEFAULT now()
);
REVOKE ALL ON TABLE briofold_gateway_qr FROM PUBLIC;

CREATE OR REPLACE FUNCTION briofold_gateway_qr_set(p_workspace uuid,p_environment text,p_id uuid,p_png bytea) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=public,pg_temp AS $$
DECLARE g briofold_gateways;
BEGIN
 IF NOT briofold_gateway_scope(p_workspace,p_environment) THEN RETURN NULL; END IF;
 SELECT * INTO g FROM briofold_gateways WHERE id=p_id AND workspace_id=p_workspace AND environment=p_environment
  AND deleted_at IS NULL FOR UPDATE;
 IF g.id IS NULL THEN RAISE EXCEPTION 'gateway not found' USING ERRCODE='P7204'; END IF;
 IF p_png IS NULL THEN
  DELETE FROM briofold_gateway_qr WHERE gateway_id=g.id;
  UPDATE briofold_gateways SET qr_object_key=NULL,version=version+1,updated_at=now() WHERE id=g.id RETURNING * INTO g;
 ELSE
  BEGIN
   INSERT INTO briofold_gateway_qr(gateway_id,png) VALUES(g.id,p_png)
   ON CONFLICT(gateway_id) DO UPDATE SET png=EXCLUDED.png,updated_at=now();
  EXCEPTION WHEN check_violation THEN RAISE EXCEPTION 'invalid gateway' USING ERRCODE='P7201';
  END;
  UPDATE briofold_gateways SET qr_object_key='gateway-qr/'||g.id||'.png',version=version+1,updated_at=now() WHERE id=g.id RETURNING * INTO g;
 END IF;
 RETURN briofold_gateway_json(g);
END $$;

-- The shop's own QR (dashboard preview).
CREATE OR REPLACE FUNCTION briofold_gateway_qr_get(p_workspace uuid,p_environment text,p_id uuid) RETURNS bytea
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=public,pg_temp AS $$
BEGIN
 IF NOT briofold_gateway_scope(p_workspace,p_environment) THEN RETURN NULL; END IF;
 RETURN (SELECT q.png FROM briofold_gateway_qr q JOIN briofold_gateways g ON g.id=q.gateway_id
  WHERE g.id=p_id AND g.workspace_id=p_workspace AND g.environment=p_environment AND g.deleted_at IS NULL AND g.qr_object_key IS NOT NULL);
END $$;

-- Checkout: the QR of the gateway of the number the customer picked, while the checkout is open.
CREATE OR REPLACE FUNCTION briofold_checkout_qr(p_digest text) RETURNS bytea
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=public,pg_temp AS $$
DECLARE t pg05_checkout_tokens; a payment_attempts;
BEGIN
 t:=briofold_proof_checkout(p_digest);
 IF t.intent_id IS NULL OR pg05_intent_state(t.workspace_id,t.environment,t.intent_id)<>'awaiting_payment' THEN RETURN NULL; END IF;
 SELECT * INTO a FROM payment_attempts WHERE workspace_id=t.workspace_id AND environment=t.environment AND intent_id=t.intent_id
  ORDER BY issued_at DESC LIMIT 1;
 RETURN (SELECT q.png FROM briofold_gateway_accounts m JOIN briofold_gateways g ON g.id=m.gateway_id AND g.deleted_at IS NULL AND g.qr_object_key IS NOT NULL
  JOIN briofold_gateway_qr q ON q.gateway_id=g.id
  WHERE m.account_id=a.receiving_account_id AND m.workspace_id=a.workspace_id AND m.environment=a.environment);
END $$;

REVOKE ALL ON FUNCTION briofold_gateway_qr_set(uuid,text,uuid,bytea),briofold_gateway_qr_get(uuid,text,uuid),briofold_checkout_qr(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION briofold_gateway_qr_set(uuid,text,uuid,bytea),briofold_gateway_qr_get(uuid,text,uuid),briofold_checkout_qr(text) TO ekmivo_finance_reader;
COMMIT;
