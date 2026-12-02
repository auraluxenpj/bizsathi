-- 0156: source-authorized read endpoint for product-variant approval history.
-- Cost fields are redacted unless the caller retains the existing purchase-price permission.
CREATE OR REPLACE FUNCTION public.list_product_variant_record_change_requests(_business_id uuid)
RETURNS TABLE (
  request_id uuid,
  source_record_id uuid,
  operation text,
  reason text,
  source_snapshot jsonb,
  proposed_snapshot jsonb,
  requested_by uuid,
  requested_at timestamptz,
  decision text,
  decision_reason text,
  decided_by uuid,
  decided_at timestamptz,
  execution_id uuid,
  execution_outcome text,
  executed_at timestamptz
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $fn$
DECLARE
  actor_rank smallint;
  can_view_cost boolean;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication is required' USING ERRCODE='42501';
  END IF;
  actor_rank := COALESCE(public.business_role_rank(_business_id,auth.uid()),0);
  IF actor_rank<=0 OR NOT public.has_permission(_business_id,'inventory.view') THEN
    RAISE EXCEPTION 'Inventory view permission is required' USING ERRCODE='42501';
  END IF;
  can_view_cost := public.has_permission(_business_id,'other.purchase_price');

  RETURN QUERY
  SELECT
    r.id,r.source_record_id,r.operation,r.reason,
    CASE WHEN can_view_cost THEN r.source_snapshot ELSE r.source_snapshot-'purchase_price' END,
    CASE WHEN can_view_cost OR r.proposed_snapshot IS NULL THEN r.proposed_snapshot
         ELSE r.proposed_snapshot-'purchase_price' END,
    r.requested_by,r.created_at,
    COALESCE(d.decision,'pending'::text),
    d.decision_reason,d.actor_id,d.created_at,
    e.id,e.outcome,e.created_at
  FROM public.record_change_requests r
  JOIN public.record_change_action_registry a ON a.id=r.action_id
  JOIN public.product_variants v
    ON v.id=r.source_record_id AND v.business_id=r.business_id
  LEFT JOIN LATERAL (
    SELECT x.decision,x.decision_reason,x.actor_id,x.created_at
    FROM public.record_change_decisions x
    WHERE x.request_id=r.id
    ORDER BY x.created_at DESC,x.id DESC LIMIT 1
  ) d ON true
  LEFT JOIN LATERAL (
    SELECT x.id,x.outcome,x.created_at
    FROM public.record_change_executions x
    WHERE x.request_id=r.id
    ORDER BY x.created_at DESC,x.id DESC LIMIT 1
  ) e ON true
  WHERE r.scope_kind='business'
    AND r.business_id=_business_id
    AND a.domain_code='inventory'
    AND a.action_code='variant_edit'
    AND (r.requested_by=auth.uid() OR actor_rank>=50)
    AND (r.branch_id IS NULL OR public.can_access_branch(r.business_id,r.branch_id))
  ORDER BY r.created_at DESC,r.id DESC
  LIMIT 200;
END;
$fn$;

REVOKE ALL ON FUNCTION public.list_product_variant_record_change_requests(uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.list_product_variant_record_change_requests(uuid) TO authenticated;
COMMENT ON FUNCTION public.list_product_variant_record_change_requests(uuid) IS
  'Lists product-variant approval requests only within the caller business and inventory.view scope; purchase-price fields are redacted unless the caller retains other.purchase_price.';
