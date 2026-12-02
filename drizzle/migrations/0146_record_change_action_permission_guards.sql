-- 0146: enforce the action's existing business permission at request and review time.
-- This preserves explicit member denials and branch authorization in addition to role rank.
CREATE OR REPLACE FUNCTION public.guard_record_change_request_insert()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $fn$
DECLARE
  registry public.record_change_action_registry%ROWTYPE;
BEGIN
  IF auth.uid() IS NULL OR NEW.requested_by IS DISTINCT FROM auth.uid() THEN
    RAISE EXCEPTION 'Authenticated requester identity is required' USING ERRCODE='42501';
  END IF;
  SELECT * INTO registry
  FROM public.record_change_action_registry
  WHERE id=NEW.action_id AND is_active
    AND scope_kind=NEW.scope_kind AND operation=NEW.operation;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Record-change action is not registered or active' USING ERRCODE='42501';
  END IF;
  IF NEW.scope_kind='business' THEN
    IF COALESCE(public.business_role_rank(NEW.business_id,auth.uid()),0)<=0
       OR NOT public.has_permission(NEW.business_id,registry.permission_key) THEN
      RAISE EXCEPTION 'Business membership and action permission are required' USING ERRCODE='42501';
    END IF;
    IF NEW.branch_id IS NOT NULL AND NOT public.can_access_branch(NEW.business_id,NEW.branch_id) THEN
      RAISE EXCEPTION 'Branch access is required' USING ERRCODE='42501';
    END IF;
  ELSE
    IF NOT rental_private.has_role(NEW.workspace_id,'accountant') THEN
      RAISE EXCEPTION 'Rental accountant or owner access is required' USING ERRCODE='42501';
    END IF;
  END IF;
  RETURN NEW;
END;
$fn$;

CREATE OR REPLACE FUNCTION public.guard_record_change_decision_insert()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $fn$
DECLARE
  req public.record_change_requests%ROWTYPE;
  registry public.record_change_action_registry%ROWTYPE;
  requester_rank smallint;
  reviewer_rank smallint;
BEGIN
  IF auth.uid() IS NULL OR NEW.actor_id IS DISTINCT FROM auth.uid() THEN
    RAISE EXCEPTION 'Authenticated reviewer identity is required' USING ERRCODE='42501';
  END IF;
  SELECT * INTO req FROM public.record_change_requests WHERE id=NEW.request_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Record-change request not found'; END IF;
  IF NEW.decision='withdrawn' THEN
    IF req.requested_by<>auth.uid() THEN
      RAISE EXCEPTION 'Only the requester can withdraw a request' USING ERRCODE='42501';
    END IF;
  ELSE
    IF req.requested_by=auth.uid() THEN
      RAISE EXCEPTION 'Requesters cannot approve or reject their own request' USING ERRCODE='42501';
    END IF;
    IF req.scope_kind='business' THEN
      SELECT * INTO registry FROM public.record_change_action_registry WHERE id=req.action_id;
      reviewer_rank := COALESCE(public.business_role_rank(req.business_id,auth.uid()),0);
      requester_rank := COALESCE(public.business_role_rank(req.business_id,req.requested_by),0);
      IF reviewer_rank<80 OR reviewer_rank<=requester_rank
         OR NOT public.has_permission(req.business_id,registry.permission_key) THEN
        RAISE EXCEPTION 'A higher-authority reviewer with the action permission is required' USING ERRCODE='42501';
      END IF;
      IF req.branch_id IS NOT NULL AND NOT public.can_access_branch(req.business_id,req.branch_id) THEN
        RAISE EXCEPTION 'Reviewer does not have access to the source branch' USING ERRCODE='42501';
      END IF;
    ELSE
      IF NOT rental_private.has_role(req.workspace_id,'owner') THEN
        RAISE EXCEPTION 'Only the rental workspace owner can review requests' USING ERRCODE='42501';
      END IF;
    END IF;
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.record_change_decisions d
    WHERE d.request_id=NEW.request_id AND d.decision IN ('approved','rejected','withdrawn')
  ) THEN
    RAISE EXCEPTION 'This request already has a final decision' USING ERRCODE='23505';
  END IF;
  RETURN NEW;
END;
$fn$;
