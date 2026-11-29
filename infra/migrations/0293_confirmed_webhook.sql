-- 0293: Payment automation Phase 12b, webhook for checkouts paid without an SMS match
-- (flag BRIOFOLD_PAYMENT_GATEWAYS_ENABLED). Apply to BOTH financial realms after 0292.
-- Owner decision 2026-11-30: a new event 'payment.confirmed' is sent when a checkout is paid through a
-- provider API (bKash/Nagad/SSLCommerz/PayStation/Stripe/PayPal/Cryptomus) or confirmed by the shop from a
-- receipt, and only to webhook endpoints that turned it on (default off), so existing store plugins that
-- only know 'payment.verified' are not affected. One event per checkout. 'payment.verified' is unchanged.
-- Safe to run twice; stops if the event-type rule is not the one 0017 left.
BEGIN;
DO $$
DECLARE def text;
BEGIN
 IF to_regprocedure('briofold_gateway_report(uuid,text,timestamptz,timestamptz)') IS NULL THEN RAISE EXCEPTION '0293 requires 0292'; END IF;
 SELECT pg_get_constraintdef(oid) INTO def FROM pg_constraint WHERE conrelid='pg07_events'::regclass AND conname='pg07_event_types';
 IF def IS NULL THEN RAISE EXCEPTION '0293: pg07_event_types not found'; END IF;
 IF position('payment.confirmed' IN def)=0 THEN
  IF def<>'CHECK ((event_type = ANY (ARRAY[''payment.verified''::text, ''payment.exception''::text, ''payment.expired''::text, ''payment.reversed''::text, ''refund.updated''::text, ''invoice.paid''::text])))' THEN
   RAISE EXCEPTION '0293: pg07_event_types is not the 0017 rule: %',def; END IF;
  ALTER TABLE pg07_events DROP CONSTRAINT pg07_event_types;
  ALTER TABLE pg07_events ADD CONSTRAINT pg07_event_types CHECK(event_type IN ('payment.verified','payment.exception','payment.expired',
   'payment.reversed','refund.updated','invoice.paid','payment.confirmed'));
 END IF;
END $$;

ALTER TABLE pg08_endpoints ADD COLUMN IF NOT EXISTS confirmed_events boolean NOT NULL DEFAULT false;
CREATE UNIQUE INDEX IF NOT EXISTS briofold_confirmed_event_once ON pg07_events(workspace_id,environment,(payload->'data'->>'payment_intent_id'))
 WHERE event_type='payment.confirmed';

CREATE OR REPLACE FUNCTION briofold_emit_confirmed() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=public,pg_temp AS $$
DECLARE i payment_intents; ev uuid; api text;
BEGIN
 SELECT * INTO i FROM payment_intents WHERE workspace_id=NEW.workspace_id AND environment=NEW.environment AND id=NEW.intent_id;
 IF i.id IS NULL THEN RETURN NULL; END IF;
 api:=CASE WHEN NEW.decision_reason LIKE 'api\_%' THEN substr(NEW.decision_reason,5) END;
 INSERT INTO pg07_events(workspace_id,environment,payment_id,event_type,payload)
 VALUES(NEW.workspace_id,NEW.environment,NULL,'payment.confirmed',jsonb_build_object('schema_version',1,'type','payment.confirmed',
  'workspace_id',NEW.workspace_id,'environment',NEW.environment,'occurred_at',now(),
  'data',jsonb_build_object('payment_intent_id',i.id,'merchant_reference',i.merchant_reference,'amount_minor',i.amount_minor,'currency','BDT',
   'confirmation',CASE WHEN api IS NULL THEN 'shop_receipt' ELSE 'provider_api' END,'provider',api,
   'confirmed_at',COALESCE(NEW.decided_at,now()),'status','COMPLETED')))
 ON CONFLICT (workspace_id,environment,(payload->'data'->>'payment_intent_id')) WHERE event_type='payment.confirmed' DO NOTHING
 RETURNING id INTO ev;
 IF ev IS NOT NULL THEN
  INSERT INTO pg08_deliveries(workspace_id,environment,endpoint_id,event_id)
  SELECT NEW.workspace_id,NEW.environment,e.id,ev FROM pg08_endpoints e
  WHERE e.workspace_id=NEW.workspace_id AND e.environment=NEW.environment AND e.active AND e.confirmed_events;
 END IF;
 RETURN NULL;
END $$;
REVOKE ALL ON FUNCTION briofold_emit_confirmed() FROM PUBLIC;
DROP TRIGGER IF EXISTS briofold_confirmed_webhook ON briofold_payment_proofs;
CREATE TRIGGER briofold_confirmed_webhook AFTER INSERT OR UPDATE OF state ON briofold_payment_proofs
 FOR EACH ROW WHEN (NEW.state='approved') EXECUTE FUNCTION briofold_emit_confirmed();

-- Dashboard: webhook endpoints (host only) and the switch.
CREATE OR REPLACE FUNCTION briofold_webhook_endpoints(p_workspace uuid,p_environment text) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=public,pg_temp AS $$
 SELECT CASE WHEN NOT briofold_gateway_scope(p_workspace,p_environment) THEN NULL ELSE COALESCE((
  SELECT jsonb_agg(jsonb_build_object('id',e.id,'host',substring(e.url from '^https?://([^/?#:]+)'),'active',e.active,'confirmed_events',e.confirmed_events)
   ORDER BY e.id) FROM pg08_endpoints e WHERE e.workspace_id=p_workspace AND e.environment=p_environment),'[]'::jsonb) END
$$;

CREATE OR REPLACE FUNCTION briofold_webhook_confirmed_set(p_workspace uuid,p_environment text,p_endpoint uuid,p_on boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=public,pg_temp AS $$
BEGIN
 IF NOT briofold_gateway_scope(p_workspace,p_environment) THEN RETURN NULL; END IF;
 IF p_on IS NULL THEN RAISE EXCEPTION 'invalid gateway' USING ERRCODE='P7201'; END IF;
 UPDATE pg08_endpoints SET confirmed_events=p_on WHERE workspace_id=p_workspace AND environment=p_environment AND id=p_endpoint;
 IF NOT FOUND THEN RAISE EXCEPTION 'endpoint not found' USING ERRCODE='P7204'; END IF;
 RETURN briofold_webhook_endpoints(p_workspace,p_environment);
END $$;
REVOKE ALL ON FUNCTION briofold_webhook_endpoints(uuid,text),briofold_webhook_confirmed_set(uuid,text,uuid,boolean) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION briofold_webhook_endpoints(uuid,text),briofold_webhook_confirmed_set(uuid,text,uuid,boolean) TO ekmivo_finance_reader;
COMMIT;
