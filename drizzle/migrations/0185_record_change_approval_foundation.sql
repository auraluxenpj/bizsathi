-- Reconstructed, tracked source for the shared authority-approved record-change engine.
-- Domain adapters remain inactive until their own source and tests are tracked.
BEGIN;

CREATE TABLE IF NOT EXISTS public.record_change_action_registry (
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

CREATE TABLE IF NOT EXISTS public.record_change_requests (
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
  )
);

CREATE TABLE IF NOT EXISTS public.record_change_decisions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  request_id uuid NOT NULL REFERENCES public.record_change_requests(id) ON DELETE RESTRICT,
  decision text NOT NULL CHECK (decision IN ('approved','rejected','withdrawn')),
  decision_reason text NOT NULL CHECK (char_length(btrim(decision_reason)) BETWEEN 3 AND 1000),
  actor_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (request_id,id)
);

CREATE TABLE IF NOT EXISTS public.record_change_executions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  request_id uuid NOT NULL REFERENCES public.record_change_requests(id) ON DELETE RESTRICT,
  decision_id uuid NOT NULL,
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
  CONSTRAINT record_change_execution_decision_fk
    FOREIGN KEY (request_id,decision_id)
    REFERENCES public.record_change_decisions(request_id,id) ON DELETE RESTRICT,
  CONSTRAINT record_change_execution_success_version
    CHECK (outcome<>'executed' OR source_version_after IS NOT NULL),
  UNIQUE (request_id,decision_id),
  UNIQUE (request_id,idempotency_key)
);

CREATE UNIQUE INDEX IF NOT EXISTS record_change_request_idempotency_idx
  ON public.record_change_requests(scope_kind,COALESCE(business_id,workspace_id),requested_by,idempotency_key);
CREATE INDEX IF NOT EXISTS record_change_requests_business_queue_idx
  ON public.record_change_requests(business_id,created_at DESC) WHERE business_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS record_change_requests_rental_queue_idx
  ON public.record_change_requests(workspace_id,created_at DESC) WHERE workspace_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS record_change_requests_source_idx
  ON public.record_change_requests(scope_kind,source_record_id,created_at DESC);
CREATE UNIQUE INDEX IF NOT EXISTS record_change_decisions_one_final_idx
  ON public.record_change_decisions(request_id)
  WHERE decision IN ('approved','rejected','withdrawn');
CREATE INDEX IF NOT EXISTS record_change_decisions_request_idx
  ON public.record_change_decisions(request_id,created_at DESC);
CREATE INDEX IF NOT EXISTS record_change_executions_request_idx
  ON public.record_change_executions(request_id,created_at DESC);

-- Register known actions, but keep every action disabled until its complete adapter is tracked.
INSERT INTO public.record_change_action_registry
  (scope_kind,domain_code,action_code,operation,handler_key,payload_version,permission_key,is_active)
VALUES
  ('business','inventory','variant_edit','edit','inventory.variant.edit',1,'inventory.edit',false),
  ('business','parties','customer_credit_limit_edit','edit','parties.customer.credit_limit',1,'customers.edit',false),
  ('business','parties','customer_delete','delete','parties.customer.deactivate',1,'customers.delete',false),
  ('business','parties','customer_edit','edit','parties.customer.edit',1,'customers.edit',false),
  ('business','parties','supplier_delete','delete','parties.supplier.deactivate',1,'suppliers.delete',false),
  ('business','parties','supplier_edit','edit','parties.supplier.edit',1,'suppliers.edit',false),
  ('business','quotations','quotation_edit','edit','commerce.quotation.edit',1,'sales.edit',false),
  ('business','workspace','bill_meta_delete','delete','workspace.bill.meta.delete',1,'features.business_cards',false),
  ('business','workspace','bill_meta_edit','edit','workspace.bill.meta.edit',1,'features.business_cards',false)
ON CONFLICT (scope_kind,domain_code,action_code) DO UPDATE
SET handler_key=EXCLUDED.handler_key,
    payload_version=EXCLUDED.payload_version,
    permission_key=EXCLUDED.permission_key,
    is_active=false;

CREATE OR REPLACE FUNCTION public.guard_record_change_append_only()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=''
AS $function$
BEGIN
  RAISE EXCEPTION 'Record-change evidence is append-only'
    USING ERRCODE='42501';
END;
$function$;

CREATE OR REPLACE FUNCTION public.guard_record_change_request_insert()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=''
AS $function$
DECLARE registry public.record_change_action_registry%ROWTYPE;
BEGIN
  IF auth.uid() IS NULL OR NEW.requested_by IS DISTINCT FROM auth.uid() THEN
    RAISE EXCEPTION 'Authenticated requester identity is required' USING ERRCODE='42501';
  END IF;
  SELECT * INTO registry FROM public.record_change_action_registry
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
$function$;

CREATE OR REPLACE FUNCTION public.guard_record_change_decision_insert()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=''
AS $function$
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
      reviewer_rank:=COALESCE(public.business_role_rank(req.business_id,auth.uid()),0);
      requester_rank:=COALESCE(public.business_role_rank(req.business_id,req.requested_by),0);
      IF reviewer_rank<80 OR reviewer_rank<requester_rank
         OR NOT public.has_permission(req.business_id,registry.permission_key) THEN
        RAISE EXCEPTION 'An independent reviewer with sufficient authority and action permission is required' USING ERRCODE='42501';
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
$function$;

CREATE OR REPLACE FUNCTION public.guard_record_change_execution_insert()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=''
AS $function$
DECLARE
  req public.record_change_requests%ROWTYPE;
  decision_row public.record_change_decisions%ROWTYPE;
  registry public.record_change_action_registry%ROWTYPE;
BEGIN
  IF auth.uid() IS NULL OR NEW.executed_by IS DISTINCT FROM auth.uid() THEN
    RAISE EXCEPTION 'Authenticated execution actor identity is required' USING ERRCODE='42501';
  END IF;
  SELECT * INTO req FROM public.record_change_requests WHERE id=NEW.request_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Record-change request not found'; END IF;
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
$function$;

CREATE OR REPLACE FUNCTION public.can_read_record_change_request(_request_id uuid)
RETURNS boolean
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path=''
AS $function$
DECLARE
  req public.record_change_requests%ROWTYPE;
  action_row public.record_change_action_registry%ROWTYPE;
  party_kind text;
  actor_rank smallint;
BEGIN
  IF auth.uid() IS NULL THEN RETURN false; END IF;
  SELECT * INTO req FROM public.record_change_requests WHERE id=_request_id;
  IF NOT FOUND THEN RETURN false; END IF;
  IF req.scope_kind='business' THEN
    actor_rank:=COALESCE(public.business_role_rank(req.business_id,auth.uid()),0);
    IF actor_rank<=0
       OR (req.requested_by<>auth.uid() AND actor_rank<50)
       OR (req.branch_id IS NOT NULL AND NOT public.can_access_branch(req.business_id,req.branch_id)) THEN
      RETURN false;
    END IF;
    SELECT * INTO action_row FROM public.record_change_action_registry WHERE id=req.action_id;
    IF NOT FOUND THEN RETURN false; END IF;
    IF action_row.domain_code='parties' THEN
      SELECT kind INTO party_kind FROM public.parties
      WHERE id=req.source_record_id AND business_id=req.business_id;
      IF NOT FOUND THEN RETURN false; END IF;
      IF party_kind='customer' THEN RETURN public.has_permission(req.business_id,'customers.view'); END IF;
      IF party_kind='supplier' THEN RETURN public.has_permission(req.business_id,'suppliers.view'); END IF;
      RETURN false;
    END IF;
    -- Unknown domains fail closed until an explicit read resolver is added.
    RETURN false;
  ELSIF req.scope_kind='rental_workspace' THEN
    IF NOT rental_private.is_member(req.workspace_id) THEN RETURN false; END IF;
    RETURN req.requested_by=auth.uid()
      OR rental_private.has_role(req.workspace_id,'accountant');
  END IF;
  RETURN false;
END;
$function$;

CREATE OR REPLACE FUNCTION public.decide_record_change_request(
  _request_id uuid,_decision text,_decision_reason text
) RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=''
AS $function$
DECLARE decision_id uuid;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication is required' USING ERRCODE='42501'; END IF;
  IF _decision NOT IN ('approved','rejected','withdrawn') THEN
    RAISE EXCEPTION 'Unsupported record-change decision';
  END IF;
  IF _decision_reason IS NULL OR char_length(btrim(_decision_reason)) NOT BETWEEN 3 AND 1000 THEN
    RAISE EXCEPTION 'A decision reason between 3 and 1000 characters is required';
  END IF;
  PERFORM 1 FROM public.record_change_requests WHERE id=_request_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Record-change request not found'; END IF;
  INSERT INTO public.record_change_decisions(request_id,decision,decision_reason,actor_id)
  VALUES(_request_id,_decision,btrim(_decision_reason),auth.uid())
  RETURNING id INTO decision_id;
  RETURN decision_id;
END;
$function$;

DROP TRIGGER IF EXISTS record_change_requests_authority ON public.record_change_requests;
CREATE TRIGGER record_change_requests_authority
BEFORE INSERT ON public.record_change_requests
FOR EACH ROW EXECUTE FUNCTION public.guard_record_change_request_insert();
DROP TRIGGER IF EXISTS record_change_decisions_authority ON public.record_change_decisions;
CREATE TRIGGER record_change_decisions_authority
BEFORE INSERT ON public.record_change_decisions
FOR EACH ROW EXECUTE FUNCTION public.guard_record_change_decision_insert();
DROP TRIGGER IF EXISTS record_change_decisions_immutable ON public.record_change_decisions;
CREATE TRIGGER record_change_decisions_immutable
BEFORE UPDATE OR DELETE ON public.record_change_decisions
FOR EACH ROW EXECUTE FUNCTION public.guard_record_change_append_only();
DROP TRIGGER IF EXISTS record_change_executions_authority ON public.record_change_executions;
CREATE TRIGGER record_change_executions_authority
BEFORE INSERT ON public.record_change_executions
FOR EACH ROW EXECUTE FUNCTION public.guard_record_change_execution_insert();
DROP TRIGGER IF EXISTS record_change_executions_immutable ON public.record_change_executions;
CREATE TRIGGER record_change_executions_immutable
BEFORE UPDATE OR DELETE ON public.record_change_executions
FOR EACH ROW EXECUTE FUNCTION public.guard_record_change_append_only();
DROP TRIGGER IF EXISTS record_change_requests_immutable ON public.record_change_requests;
CREATE TRIGGER record_change_requests_immutable
BEFORE UPDATE OR DELETE ON public.record_change_requests
FOR EACH ROW EXECUTE FUNCTION public.guard_record_change_append_only();

ALTER TABLE public.record_change_requests ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.record_change_decisions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.record_change_executions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.record_change_action_registry ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS record_change_requests_read ON public.record_change_requests;
CREATE POLICY record_change_requests_read ON public.record_change_requests
FOR SELECT TO authenticated USING (public.can_read_record_change_request(id));
DROP POLICY IF EXISTS record_change_decisions_read ON public.record_change_decisions;
CREATE POLICY record_change_decisions_read ON public.record_change_decisions
FOR SELECT TO authenticated USING (public.can_read_record_change_request(request_id));
DROP POLICY IF EXISTS record_change_executions_read ON public.record_change_executions;
CREATE POLICY record_change_executions_read ON public.record_change_executions
FOR SELECT TO authenticated USING (public.can_read_record_change_request(request_id));

REVOKE ALL ON public.record_change_action_registry,public.record_change_requests,
  public.record_change_decisions,public.record_change_executions FROM PUBLIC,anon,authenticated;
GRANT SELECT ON public.record_change_requests,public.record_change_decisions,
  public.record_change_executions TO authenticated;
REVOKE ALL ON FUNCTION public.guard_record_change_append_only() FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.guard_record_change_request_insert() FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.guard_record_change_decision_insert() FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.guard_record_change_execution_insert() FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.can_read_record_change_request(uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.can_read_record_change_request(uuid) TO authenticated;
REVOKE ALL ON FUNCTION public.decide_record_change_request(uuid,text,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.decide_record_change_request(uuid,text,text) TO authenticated;

COMMENT ON TABLE public.record_change_action_registry IS
  'Allowlisted domain adapters. An action must remain inactive until its tracked handler, permission checks and regression tests are present.';
COMMENT ON TABLE public.record_change_requests IS
  'Append-only source/proposed snapshots for authority-approved record changes.';
COMMENT ON TABLE public.record_change_decisions IS
  'Append-only approval, rejection and requester-withdrawal decisions.';
COMMENT ON TABLE public.record_change_executions IS
  'Append-only execution evidence including source versions and reversal/replacement links.';

COMMIT;
