-- 0142: append-only foundation for universal record-change approvals.
-- This migration creates evidence and action-registration tables only. It does not
-- expose a generic row mutator or change existing business/rental permissions.
-- Typed, source-specific adapters are required before any action is registered.

CREATE TABLE public.record_change_action_registry (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  scope_kind text NOT NULL CHECK (scope_kind IN ('business','rental_workspace')),
  domain_code text NOT NULL CHECK (domain_code ~ '^[a-z][a-z0-9_]{1,49}$'),
  action_code text NOT NULL CHECK (action_code ~ '^[a-z][a-z0-9_]{1,49}$'),
  operation text NOT NULL CHECK (operation IN ('edit','delete','cancel','correct')),
  handler_key text NOT NULL CHECK (handler_key ~ '^[a-z][a-z0-9_.]{2,99}$'),
  payload_version integer NOT NULL DEFAULT 1 CHECK (payload_version > 0),
  permission_key text NOT NULL CHECK (permission_key ~ '^[a-z][a-z0-9_.]{2,99}$'),
  is_active boolean NOT NULL DEFAULT false,
  created_at timestamptz NOT NULL DEFAULT now(),
  created_by uuid REFERENCES auth.users(id) ON DELETE RESTRICT,
  UNIQUE (scope_kind,domain_code,action_code),
  UNIQUE (scope_kind,handler_key)
);
COMMENT ON TABLE public.record_change_action_registry IS
  'Reviewed typed action registry. Entries remain inactive until a matching domain adapter and security tests are deployed.';

CREATE TABLE public.record_change_requests (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  scope_kind text NOT NULL CHECK (scope_kind IN ('business','rental_workspace')),
  business_id uuid REFERENCES public.businesses(id) ON DELETE RESTRICT,
  workspace_id uuid REFERENCES public.rental_workspaces(id) ON DELETE RESTRICT,
  branch_id uuid,
  action_id uuid NOT NULL REFERENCES public.record_change_action_registry(id) ON DELETE RESTRICT,
  source_record_id uuid NOT NULL,
  source_version text NOT NULL CHECK (char_length(source_version) BETWEEN 1 AND 256),
  source_schema_version integer NOT NULL DEFAULT 1 CHECK (source_schema_version > 0),
  operation text NOT NULL CHECK (operation IN ('edit','delete','cancel','correct')),
  reason text NOT NULL CHECK (char_length(btrim(reason)) BETWEEN 3 AND 1000),
  source_snapshot jsonb NOT NULL CHECK (pg_column_size(source_snapshot) <= 131072),
  proposed_snapshot jsonb CHECK (proposed_snapshot IS NULL OR pg_column_size(proposed_snapshot) <= 131072),
  requested_by uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
  idempotency_key text NOT NULL CHECK (char_length(idempotency_key) BETWEEN 8 AND 160),
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT record_change_scope_exactly_one CHECK (
    (scope_kind='business' AND business_id IS NOT NULL AND workspace_id IS NULL)
    OR (scope_kind='rental_workspace' AND workspace_id IS NOT NULL AND business_id IS NULL AND branch_id IS NULL)
  ),
  CONSTRAINT record_change_operation_matches_action CHECK (operation IN ('edit','delete','cancel','correct'))
);
CREATE UNIQUE INDEX record_change_request_idempotency_idx
  ON public.record_change_requests(scope_kind, COALESCE(business_id,workspace_id), requested_by, idempotency_key);
CREATE INDEX record_change_requests_business_queue_idx
  ON public.record_change_requests(business_id,created_at DESC) WHERE business_id IS NOT NULL;
CREATE INDEX record_change_requests_rental_queue_idx
  ON public.record_change_requests(workspace_id,created_at DESC) WHERE workspace_id IS NOT NULL;
CREATE INDEX record_change_requests_source_idx
  ON public.record_change_requests(scope_kind,source_record_id,created_at DESC);

CREATE TABLE public.record_change_decisions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  request_id uuid NOT NULL REFERENCES public.record_change_requests(id) ON DELETE RESTRICT,
  decision text NOT NULL CHECK (decision IN ('approved','rejected','withdrawn')),
  decision_reason text NOT NULL CHECK (char_length(btrim(decision_reason)) BETWEEN 3 AND 1000),
  actor_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (request_id,id)
);
CREATE INDEX record_change_decisions_request_idx
  ON public.record_change_decisions(request_id,created_at DESC);
-- The partial unique index is the concurrency-safe final-decision gate; the trigger
-- below supplies the clearer authorization error for ordinary sequential attempts.
CREATE UNIQUE INDEX record_change_decisions_one_final_idx
  ON public.record_change_decisions(request_id)
  WHERE decision IN ('approved','rejected','withdrawn');

CREATE TABLE public.record_change_executions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  request_id uuid NOT NULL REFERENCES public.record_change_requests(id) ON DELETE RESTRICT,
  decision_id uuid NOT NULL REFERENCES public.record_change_decisions(id) ON DELETE RESTRICT,
  handler_key text NOT NULL CHECK (handler_key ~ '^[a-z][a-z0-9_.]{2,99}$'),
  outcome text NOT NULL CHECK (outcome IN ('executed','failed','stale','blocked')),
  source_version_before text NOT NULL,
  source_version_after text,
  result_record_id uuid,
  linked_reversal_id uuid,
  linked_replacement_id uuid,
  failure_code text CHECK (failure_code IS NULL OR char_length(failure_code)<=100),
  failure_detail text CHECK (failure_detail IS NULL OR char_length(failure_detail)<=1000),
  idempotency_key text NOT NULL CHECK (char_length(idempotency_key) BETWEEN 8 AND 160),
  executed_by uuid REFERENCES auth.users(id) ON DELETE RESTRICT,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (request_id,idempotency_key),
  UNIQUE (request_id,decision_id)
);
CREATE INDEX record_change_executions_request_idx
  ON public.record_change_executions(request_id,created_at DESC);

-- All evidence is append-only. Request state is derived from decision/execution events;
-- there is no mutable status column that can diverge from the event history.
CREATE OR REPLACE FUNCTION public.guard_record_change_append_only()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $fn$
BEGIN
  RAISE EXCEPTION 'Record-change evidence is append-only'
    USING ERRCODE='42501';
END;
$fn$;

CREATE TRIGGER record_change_requests_immutable
  BEFORE UPDATE OR DELETE ON public.record_change_requests
  FOR EACH ROW EXECUTE FUNCTION public.guard_record_change_append_only();
CREATE TRIGGER record_change_decisions_immutable
  BEFORE UPDATE OR DELETE ON public.record_change_decisions
  FOR EACH ROW EXECUTE FUNCTION public.guard_record_change_append_only();
CREATE TRIGGER record_change_executions_immutable
  BEFORE UPDATE OR DELETE ON public.record_change_executions
  FOR EACH ROW EXECUTE FUNCTION public.guard_record_change_append_only();

-- These guards validate caller identity and tenant authority even when a future
-- SECURITY DEFINER typed adapter inserts the event. They do not execute mutations.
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
    IF COALESCE(public.business_role_rank(NEW.business_id,auth.uid()),0)<=0 THEN
      RAISE EXCEPTION 'Active business membership is required' USING ERRCODE='42501';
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

CREATE TRIGGER record_change_requests_authority
  BEFORE INSERT ON public.record_change_requests
  FOR EACH ROW EXECUTE FUNCTION public.guard_record_change_request_insert();

CREATE OR REPLACE FUNCTION public.guard_record_change_decision_insert()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $fn$
DECLARE
  req public.record_change_requests%ROWTYPE;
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
      reviewer_rank := COALESCE(public.business_role_rank(req.business_id,auth.uid()),0);
      requester_rank := COALESCE(public.business_role_rank(req.business_id,req.requested_by),0);
      IF reviewer_rank<80 OR reviewer_rank<=requester_rank THEN
        RAISE EXCEPTION 'A higher-authority business reviewer is required' USING ERRCODE='42501';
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

CREATE TRIGGER record_change_decisions_authority
  BEFORE INSERT ON public.record_change_decisions
  FOR EACH ROW EXECUTE FUNCTION public.guard_record_change_decision_insert();

CREATE OR REPLACE FUNCTION public.guard_record_change_execution_insert()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $fn$
DECLARE
  req public.record_change_requests%ROWTYPE;
  decision_row public.record_change_decisions%ROWTYPE;
  registry public.record_change_action_registry%ROWTYPE;
BEGIN
  IF auth.uid() IS NULL OR NEW.executed_by IS DISTINCT FROM auth.uid() THEN
    RAISE EXCEPTION 'Authenticated execution actor identity is required' USING ERRCODE='42501';
  END IF;
  SELECT * INTO req FROM public.record_change_requests WHERE id=NEW.request_id;
  SELECT * INTO decision_row FROM public.record_change_decisions WHERE id=NEW.decision_id;
  IF NOT FOUND OR decision_row.request_id IS DISTINCT FROM NEW.request_id OR decision_row.decision<>'approved' THEN
    RAISE EXCEPTION 'An approved decision for this request is required' USING ERRCODE='42501';
  END IF;
  SELECT * INTO registry FROM public.record_change_action_registry WHERE id=req.action_id;
  IF NOT FOUND OR registry.is_active IS DISTINCT FROM true OR registry.handler_key IS DISTINCT FROM NEW.handler_key THEN
    RAISE EXCEPTION 'Execution handler is not the registered active domain adapter' USING ERRCODE='42501';
  END IF;
  IF NEW.outcome='executed' AND NEW.source_version_after IS NULL THEN
    RAISE EXCEPTION 'Successful execution must record the resulting source version';
  END IF;
  RETURN NEW;
END;
$fn$;

CREATE TRIGGER record_change_executions_authority
  BEFORE INSERT ON public.record_change_executions
  FOR EACH ROW EXECUTE FUNCTION public.guard_record_change_execution_insert();

ALTER TABLE public.record_change_action_registry ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.record_change_requests ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.record_change_decisions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.record_change_executions ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON public.record_change_action_registry FROM PUBLIC,anon,authenticated;
REVOKE ALL ON public.record_change_requests FROM PUBLIC,anon,authenticated;
REVOKE ALL ON public.record_change_decisions FROM PUBLIC,anon,authenticated;
REVOKE ALL ON public.record_change_executions FROM PUBLIC,anon,authenticated;
GRANT ALL ON public.record_change_action_registry TO service_role;
GRANT ALL ON public.record_change_requests TO service_role;
GRANT ALL ON public.record_change_decisions TO service_role;
GRANT ALL ON public.record_change_executions TO service_role;
GRANT SELECT ON public.record_change_requests,public.record_change_decisions,public.record_change_executions TO authenticated;

CREATE POLICY record_change_requests_read ON public.record_change_requests
  FOR SELECT TO authenticated
  USING (
    (scope_kind='business'
      AND (branch_id IS NULL OR public.can_access_branch(business_id,branch_id))
      AND (requested_by=auth.uid() OR COALESCE(public.business_role_rank(business_id,auth.uid()),0)>=50))
    OR
    (scope_kind='rental_workspace' AND (
      requested_by=auth.uid()
      OR rental_private.has_role(workspace_id,'accountant')
    ))
  );
CREATE POLICY record_change_decisions_read ON public.record_change_decisions
  FOR SELECT TO authenticated
  USING (EXISTS (
    SELECT 1 FROM public.record_change_requests r
    WHERE r.id=request_id AND (
      (r.scope_kind='business'
        AND (r.branch_id IS NULL OR public.can_access_branch(r.business_id,r.branch_id))
        AND (r.requested_by=auth.uid() OR COALESCE(public.business_role_rank(r.business_id,auth.uid()),0)>=50))
      OR (r.scope_kind='rental_workspace' AND (
        r.requested_by=auth.uid()
        OR rental_private.has_role(r.workspace_id,'accountant')
      ))
    )
  ));
CREATE POLICY record_change_executions_read ON public.record_change_executions
  FOR SELECT TO authenticated
  USING (EXISTS (
    SELECT 1 FROM public.record_change_requests r
    WHERE r.id=request_id AND (
      (r.scope_kind='business'
        AND (r.branch_id IS NULL OR public.can_access_branch(r.business_id,r.branch_id))
        AND (r.requested_by=auth.uid() OR COALESCE(public.business_role_rank(r.business_id,auth.uid()),0)>=50))
      OR (r.scope_kind='rental_workspace' AND (
        r.requested_by=auth.uid()
        OR rental_private.has_role(r.workspace_id,'accountant')
      ))
    )
  ));

REVOKE ALL ON FUNCTION public.guard_record_change_append_only() FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.guard_record_change_request_insert() FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.guard_record_change_decision_insert() FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.guard_record_change_execution_insert() FROM PUBLIC,anon,authenticated;

COMMENT ON TABLE public.record_change_requests IS
  'Immutable request envelope and source/proposed snapshots. Source-specific typed adapters must capture snapshots from trusted database reads.';
COMMENT ON TABLE public.record_change_decisions IS
  'Append-only approval/rejection/withdrawal decisions. Requesters cannot approve or reject their own requests.';
COMMENT ON TABLE public.record_change_executions IS
  'Append-only adapter execution evidence. Posted ledgers must be corrected through existing compensating posting engines.';
