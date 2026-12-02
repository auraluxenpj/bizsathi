-- 0162: expose source-scoped Bill Gallery cleanup state without exposing the outbox.
CREATE OR REPLACE FUNCTION public.list_bill_record_change_requests_v2(_business_id uuid)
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
  executed_at timestamptz,
  cleanup_state text,
  cleanup_attempts integer,
  cleanup_error text
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $fn$
DECLARE actor_rank smallint;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication is required' USING ERRCODE='42501'; END IF;
  actor_rank:=COALESCE(public.business_role_rank(_business_id,auth.uid()),0);
  IF actor_rank<=0 OR NOT public.has_permission(_business_id,'features.business_cards') THEN
    RAISE EXCEPTION 'Bill Gallery access is required' USING ERRCODE='42501';
  END IF;
  RETURN QUERY
  SELECT r.id,r.source_record_id,r.operation,r.reason,r.source_snapshot,r.proposed_snapshot,
    r.requested_by,r.created_at,COALESCE(d.decision,'pending'::text),
    d.decision_reason,d.actor_id,d.created_at,e.id,e.outcome,e.created_at,
    c.state,c.attempts,c.last_error
  FROM public.record_change_requests r
  JOIN public.record_change_action_registry a ON a.id=r.action_id
  JOIN public.business_bills b ON b.id=r.source_record_id AND b.business_id=r.business_id
  LEFT JOIN LATERAL (
    SELECT x.decision,x.decision_reason,x.actor_id,x.created_at
    FROM public.record_change_decisions x WHERE x.request_id=r.id
    ORDER BY x.created_at DESC,x.id DESC LIMIT 1
  ) d ON true
  LEFT JOIN LATERAL (
    SELECT x.id,x.outcome,x.created_at
    FROM public.record_change_executions x WHERE x.request_id=r.id
    ORDER BY x.created_at DESC,x.id DESC LIMIT 1
  ) e ON true
  LEFT JOIN public.bill_storage_cleanup_outbox c
    ON c.bill_id=r.source_record_id AND r.operation='delete'
  WHERE r.scope_kind='business' AND r.business_id=_business_id
    AND a.domain_code='workspace' AND a.action_code IN ('bill_meta_edit','bill_meta_delete')
    AND (r.requested_by=auth.uid() OR actor_rank>=50)
  ORDER BY r.created_at DESC,r.id DESC LIMIT 200;
END;
$fn$;
REVOKE ALL ON FUNCTION public.list_bill_record_change_requests_v2(uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.list_bill_record_change_requests_v2(uuid) TO authenticated;
