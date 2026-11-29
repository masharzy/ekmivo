-- 0286: Payment automation Phase 11b, Nagad API gateway (flag BRIOFOLD_PAYMENT_GATEWAYS_ENABLED).
-- Apply to BOTH financial realms after 0285. Same path as bKash API (0285): the database confirms a checkout
-- only when Nagad's verify answer says Success for exactly the amount this checkout asked, once.
-- Adds the provider and a scoped lookup of a gateway's provider, so the API server knows which credentials
-- to check before sealing them. Safe to run twice.
BEGIN;
DO $$BEGIN
 IF to_regprocedure('briofold_api_payment_finish(text,text,text,bigint,text)') IS NULL THEN RAISE EXCEPTION '0286 requires 0285'; END IF;
END $$;

INSERT INTO briofold_providers(code,name,kind,types,logo,legacy_method,position) VALUES
 ('nagad_api','Nagad API','api','{api}','nagad',NULL,810)
ON CONFLICT(code) DO UPDATE SET name=EXCLUDED.name,kind=EXCLUDED.kind,types=EXCLUDED.types,logo=EXCLUDED.logo,position=EXCLUDED.position;

CREATE OR REPLACE FUNCTION briofold_gateway_api_provider(p_workspace uuid,p_environment text,p_id uuid) RETURNS text
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=public,pg_temp AS $$
DECLARE v text;
BEGIN
 IF NOT briofold_gateway_scope(p_workspace,p_environment) THEN RETURN NULL; END IF;
 SELECT g.provider INTO v FROM briofold_gateways g JOIN briofold_providers p ON p.code=g.provider AND p.kind='api'
 WHERE g.id=p_id AND g.workspace_id=p_workspace AND g.environment=p_environment AND g.deleted_at IS NULL;
 RETURN v;
END $$;
REVOKE ALL ON FUNCTION briofold_gateway_api_provider(uuid,text,uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION briofold_gateway_api_provider(uuid,text,uuid) TO ekmivo_finance_reader;
COMMIT;
