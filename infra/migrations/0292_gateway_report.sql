-- 0292: Payment automation Phase 12a, "Payment methods" report by gateway (flag BRIOFOLD_PAYMENT_GATEWAYS_ENABLED).
-- Apply to BOTH financial realms after 0291. Read only. The existing report (pg13_reports) counts only
-- payments matched from SMS; this one also counts API payments (bKash/Nagad/SSLCommerz/PayStation/Stripe/
-- PayPal/Cryptomus) and checkouts the shop confirmed from a receipt (bank, USD/crypto by hand, others).
-- Amounts are in Taka (the order's own amount); USD totals are shown beside the API gateways that charge in USD.
-- Receipt-confirmed checkouts are not tied to one gateway (the receipt does not say which), so they are one line.
-- Safe to run twice.
BEGIN;
DO $$BEGIN
 IF NOT EXISTS(SELECT 1 FROM briofold_providers WHERE code='cryptomus_api') THEN RAISE EXCEPTION '0292 requires 0291'; END IF;
END $$;

CREATE OR REPLACE FUNCTION briofold_gateway_report(p_workspace uuid,p_environment text,p_from timestamptz,p_to timestamptz) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=public,pg_temp AS $$
BEGIN
 IF NOT briofold_gateway_scope(p_workspace,p_environment) THEN RETURN NULL; END IF;
 IF p_from IS NULL OR p_to IS NULL OR p_to<=p_from OR p_to-p_from>interval '366 days' THEN
  RAISE EXCEPTION 'invalid report range' USING ERRCODE='P7201'; END IF;
 RETURN jsonb_build_object('from',p_from,'to',p_to,'currency','BDT',
  -- Matched from SMS, by the gateway the receiving number belongs to now.
  'sms',COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.amount_minor DESC) FROM (
    SELECT g.id gateway_id,g.provider,pr.name provider_name,g.display_name,g.gateway_type AS type,
     sum(p.verified_amount_minor)::bigint amount_minor,count(*)::bigint payment_count,sum(a.charge_minor)::bigint charge_minor,sum(a.discount_minor)::bigint discount_minor
    FROM financial_payments p JOIN payment_attempts a ON a.id=p.attempt_id
    JOIN briofold_gateway_accounts m ON m.account_id=a.receiving_account_id
    JOIN briofold_gateways g ON g.id=m.gateway_id JOIN briofold_providers pr ON pr.code=g.provider
    WHERE p.workspace_id=p_workspace AND p.environment=p_environment AND p.verified_at>=p_from AND p.verified_at<p_to
    GROUP BY g.id,g.provider,pr.name,g.display_name,g.gateway_type) t),'[]'::jsonb),
  -- SMS payments on numbers not in any gateway (older setup).
  'sms_without_gateway',(SELECT jsonb_build_object('amount_minor',COALESCE(sum(p.verified_amount_minor),0)::bigint,'payment_count',count(*)::bigint)
    FROM financial_payments p JOIN payment_attempts a ON a.id=p.attempt_id
    WHERE p.workspace_id=p_workspace AND p.environment=p_environment AND p.verified_at>=p_from AND p.verified_at<p_to
     AND NOT EXISTS(SELECT 1 FROM briofold_gateway_accounts m WHERE m.account_id=a.receiving_account_id)),
  -- Paid through a provider's API (completed once, the money rule of 0285/0290).
  'api',COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.amount_minor DESC) FROM (
    SELECT g.id gateway_id,g.provider,pr.name provider_name,g.display_name,x.currency,
     sum(x.amount_minor)::bigint amount_minor,count(*)::bigint payment_count,
     CASE WHEN x.currency='BDT' THEN NULL ELSE sum(x.provider_amount)::bigint END provider_amount
    FROM briofold_api_payments x JOIN briofold_gateways g ON g.id=x.gateway_id JOIN briofold_providers pr ON pr.code=g.provider
    WHERE x.workspace_id=p_workspace AND x.environment=p_environment AND x.state='completed' AND x.completed_at>=p_from AND x.completed_at<p_to
    GROUP BY g.id,g.provider,pr.name,g.display_name,x.currency) t),'[]'::jsonb),
  -- Confirmed by the shop from a receipt (not through an API).
  'receipts',(SELECT jsonb_build_object('amount_minor',COALESCE(sum(i.amount_minor),0)::bigint,'payment_count',count(*)::bigint)
    FROM briofold_payment_proofs b JOIN payment_intents i ON i.workspace_id=b.workspace_id AND i.environment=b.environment AND i.id=b.intent_id
    WHERE b.workspace_id=p_workspace AND b.environment=p_environment AND b.state='approved' AND b.decided_at>=p_from AND b.decided_at<p_to
     AND COALESCE(b.decision_reason,'') NOT LIKE 'api\_%'));
END $$;
REVOKE ALL ON FUNCTION briofold_gateway_report(uuid,text,timestamptz,timestamptz) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION briofold_gateway_report(uuid,text,timestamptz,timestamptz) TO ekmivo_finance_reader;
COMMIT;
