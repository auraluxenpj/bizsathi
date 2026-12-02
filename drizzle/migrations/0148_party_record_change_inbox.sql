-- 0148: scoped read endpoint for the first typed approval inbox.
-- It exposes only the authenticated user's business scope and party actions.
-- Party snapshots contain contact PII, so the caller must retain the matching
-- customer/supplier view permission; SECURITY DEFINER must not bypass party RLS.
CREATE OR REPLACE FUNCTION public.list_party_record_change_requests(_business_id uuid)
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
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication is required' USING ERRCODE='42501';
  END IF;
  actor_rank := COALESCE(public.business_role_rank(_business_id,auth.uid()),0);
  IF actor_rank<=0 THEN
    RAISE EXCEPTION 'Active business membership is required' USING ERRCODE='42501';
  END IF;

  RETURN QUERY
  SELECT
    r.id,r.source_record_id,r.operation,r.reason,r.source_snapshot,r.proposed_snapshot,
    r.requested_by,r.created_at,
    COALESCE(d.decision,'pending'::text),
    d.decision_reason,d.actor_id,d.created_at,
    e.id,e.outcome,e.created_at
  FROM public.record_change_requests r
  JOIN public.record_change_action_registry a ON a.id=r.action_id
  JOIN public.parties p
    ON p.id=r.source_record_id AND p.business_id=r.business_id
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
    AND a.domain_code='parties'
    AND (r.requested_by=auth.uid() OR actor_rank>=50)
    AND (r.branch_id IS NULL OR public.can_access_branch(r.business_id,r.branch_id))
    AND CASE p.kind
      WHEN 'customer' THEN public.has_permission(_business_id,'customers.view')
      WHEN 'supplier' THEN public.has_permission(_business_id,'suppliers.view')
      ELSE false
    END
  ORDER BY r.created_at DESC,r.id DESC
  LIMIT 200;
END;
$fn$;

REVOKE ALL ON FUNCTION public.list_party_record_change_requests(uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.list_party_record_change_requests(uuid) TO authenticated;
COMMENT ON FUNCTION public.list_party_record_change_requests(uuid) IS
  'Lists party change requests in the caller business scope. Because snapshots contain contact data, the caller must retain the source kind-specific customer/supplier view permission.';
