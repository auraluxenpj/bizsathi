-- 0206: authority-approved correction workflow for append-only vehicle service schedules.
BEGIN;

ALTER TABLE public.vehicle_service_schedules
  ADD COLUMN status text NOT NULL DEFAULT 'active'
    CHECK (status IN ('active','cancelled')),
  ADD COLUMN updated_at timestamptz NOT NULL DEFAULT now();

CREATE TABLE IF NOT EXISTS record_change_private.vehicle_service_schedule_execution_context (
  backend_pid integer NOT NULL,
  transaction_id bigint NOT NULL,
  schedule_id uuid NOT NULL,
  request_id uuid NOT NULL,
  actor_id uuid NOT NULL,
  operation text NOT NULL CHECK (operation IN ('approved_edit','approved_cancel')),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY (backend_pid,transaction_id,schedule_id)
);
REVOKE ALL ON record_change_private.vehicle_service_schedule_execution_context FROM PUBLIC,anon,authenticated;

INSERT INTO public.record_change_action_registry
  (scope_kind,domain_code,action_code,operation,handler_key,payload_version,permission_key,is_active)
VALUES
  ('business','vehicles','vehicle_service_schedule_edit','edit','vehicles.service_schedule.edit',1,'expenses.edit',true),
  ('business','vehicles','vehicle_service_schedule_cancel','cancel','vehicles.service_schedule.cancel',1,'expenses.edit',true)
ON CONFLICT (scope_kind,domain_code,action_code) DO UPDATE SET
  operation=EXCLUDED.operation,handler_key=EXCLUDED.handler_key,
  payload_version=EXCLUDED.payload_version,permission_key=EXCLUDED.permission_key,
  is_active=true;

CREATE OR REPLACE FUNCTION public.guard_vehicle_record_change_request_insert()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $function$
DECLARE
  action_row public.record_change_action_registry%ROWTYPE;
  vehicle_row public.vehicle_records%ROWTYPE;
  driver_row public.vehicle_drivers%ROWTYPE;
  schedule_row public.vehicle_service_schedules%ROWTYPE;
  expected_action text;
BEGIN
  SELECT * INTO action_row FROM public.record_change_action_registry WHERE id=NEW.action_id;
  IF NOT FOUND OR action_row.domain_code<>'vehicles' THEN RETURN NEW; END IF;
  IF NEW.scope_kind<>'business' OR NEW.operation NOT IN ('edit','delete','cancel') THEN
    RAISE EXCEPTION 'Vehicle record changes support business-scoped edit, deactivation or reminder cancellation only';
  END IF;
  IF action_row.action_code IN ('vehicle_edit','vehicle_deactivate') THEN
    SELECT * INTO vehicle_row FROM public.vehicle_records
    WHERE id=NEW.source_record_id AND business_id=NEW.business_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Vehicle source is outside this business' USING ERRCODE='42501'; END IF;
    expected_action:=CASE NEW.operation WHEN 'edit' THEN 'vehicle_edit' ELSE 'vehicle_deactivate' END;
    IF NEW.branch_id IS DISTINCT FROM vehicle_row.branch_id
       OR NOT public.can_access_branch(NEW.business_id,vehicle_row.branch_id)
       OR NOT public.has_permission(NEW.business_id,'expenses.view') THEN
      RAISE EXCEPTION 'Vehicle view permission and source-branch access are required' USING ERRCODE='42501';
    END IF;
  ELSIF action_row.action_code IN ('driver_edit','driver_deactivate') THEN
    SELECT * INTO driver_row FROM public.vehicle_drivers
    WHERE id=NEW.source_record_id AND business_id=NEW.business_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Driver source is outside this business' USING ERRCODE='42501'; END IF;
    expected_action:=CASE NEW.operation WHEN 'edit' THEN 'driver_edit' ELSE 'driver_deactivate' END;
    IF NEW.branch_id IS NOT NULL OR NOT public.has_permission(NEW.business_id,'expenses.view') THEN
      RAISE EXCEPTION 'Driver view permission is required and driver records are business-scoped' USING ERRCODE='42501';
    END IF;
  ELSIF action_row.action_code IN ('vehicle_service_schedule_edit','vehicle_service_schedule_cancel') THEN
    SELECT * INTO schedule_row FROM public.vehicle_service_schedules
    WHERE id=NEW.source_record_id AND business_id=NEW.business_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Service reminder source is outside this business' USING ERRCODE='42501'; END IF;
    expected_action:=CASE NEW.operation WHEN 'edit' THEN 'vehicle_service_schedule_edit'
      WHEN 'cancel' THEN 'vehicle_service_schedule_cancel' ELSE NULL END;
    IF NEW.branch_id IS DISTINCT FROM schedule_row.branch_id
       OR NOT public.can_access_branch(NEW.business_id,schedule_row.branch_id)
       OR NOT public.has_permission(NEW.business_id,'expenses.view') THEN
      RAISE EXCEPTION 'Service reminder view permission and source-branch access are required' USING ERRCODE='42501';
    END IF;
  ELSE
    RAISE EXCEPTION 'Unknown vehicle approval action';
  END IF;
  IF action_row.action_code IS DISTINCT FROM expected_action THEN
    RAISE EXCEPTION 'Vehicle action does not match source type and operation' USING ERRCODE='42501';
  END IF;
  RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.guard_vehicle_service_schedule_approved_update()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $function$
DECLARE
  capability record;
  req public.record_change_requests%ROWTYPE;
  decision_row public.record_change_decisions%ROWTYPE;
BEGIN
  SELECT * INTO capability
  FROM record_change_private.vehicle_service_schedule_execution_context c
  WHERE c.backend_pid=pg_backend_pid() AND c.transaction_id=txid_current()
    AND c.schedule_id=OLD.id AND c.actor_id=auth.uid();
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Service reminder changes require an approved authority request'
      USING ERRCODE='42501';
  END IF;

  SELECT * INTO req FROM public.record_change_requests WHERE id=capability.request_id;
  SELECT * INTO decision_row FROM public.record_change_decisions
    WHERE request_id=capability.request_id AND decision='approved';
  IF NOT FOUND OR req.business_id<>OLD.business_id OR req.source_record_id<>OLD.id
     OR decision_row.actor_id<>auth.uid() OR req.source_version<>OLD.updated_at::text THEN
    RAISE EXCEPTION 'Approved request and unchanged service reminder version are required'
      USING ERRCODE='42501';
  END IF;

  IF NEW.id<>OLD.id OR NEW.business_id<>OLD.business_id
     OR NEW.branch_id<>OLD.branch_id OR NEW.vehicle_id<>OLD.vehicle_id
     OR NEW.created_by<>OLD.created_by OR NEW.created_at<>OLD.created_at THEN
    RAISE EXCEPTION 'Service reminder identity, vehicle, branch and creator are immutable';
  END IF;

  IF capability.operation='approved_cancel' THEN
    IF NEW.status<>'cancelled'
       OR NEW.service_name<>OLD.service_name
       OR NEW.last_service_date IS DISTINCT FROM OLD.last_service_date
       OR NEW.last_service_odometer IS DISTINCT FROM OLD.last_service_odometer
       OR NEW.due_date IS DISTINCT FROM OLD.due_date
       OR NEW.due_odometer IS DISTINCT FROM OLD.due_odometer
       OR NEW.interval_days IS DISTINCT FROM OLD.interval_days
       OR NEW.interval_km IS DISTINCT FROM OLD.interval_km
       OR NEW.notes IS DISTINCT FROM OLD.notes THEN
      RAISE EXCEPTION 'Cancellation may only change the reminder status';
    END IF;
  ELSIF capability.operation='approved_edit' THEN
    IF NEW.status<>OLD.status THEN
      RAISE EXCEPTION 'Editing cannot change reminder status';
    END IF;
  ELSE
    RAISE EXCEPTION 'Invalid service reminder approval capability' USING ERRCODE='42501';
  END IF;
  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS vehicle_service_schedules_approved_update ON public.vehicle_service_schedules;
CREATE TRIGGER vehicle_service_schedules_approved_update
BEFORE UPDATE ON public.vehicle_service_schedules
FOR EACH ROW EXECUTE FUNCTION public.guard_vehicle_service_schedule_approved_update();

REVOKE UPDATE,DELETE ON public.vehicle_service_schedules FROM PUBLIC,anon,authenticated;
GRANT SELECT,INSERT ON public.vehicle_service_schedules TO authenticated;

CREATE OR REPLACE FUNCTION public.request_vehicle_service_schedule_change(
  _business_id uuid,_schedule_id uuid,_operation text,_proposed jsonb,
  _reason text,_idempotency_key text
) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $function$
DECLARE
  schedule_row public.vehicle_service_schedules%ROWTYPE;
  action_row public.record_change_action_registry%ROWTYPE;
  existing_request public.record_change_requests%ROWTYPE;
  v_action_code text;
  request_id uuid;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication is required' USING ERRCODE='42501'; END IF;
  IF _operation NOT IN ('edit','cancel') THEN RAISE EXCEPTION 'Only edit or cancel is supported'; END IF;
  IF _reason IS NULL OR char_length(btrim(_reason)) NOT BETWEEN 3 AND 1000 THEN
    RAISE EXCEPTION 'A reason between 3 and 1000 characters is required';
  END IF;
  IF _idempotency_key IS NULL OR char_length(_idempotency_key) NOT BETWEEN 8 AND 160 THEN
    RAISE EXCEPTION 'A valid idempotency key is required';
  END IF;

  SELECT * INTO schedule_row FROM public.vehicle_service_schedules
  WHERE id=_schedule_id AND business_id=_business_id FOR UPDATE;
  IF NOT FOUND OR schedule_row.status<>'active'
     OR NOT public.can_access_branch(_business_id,schedule_row.branch_id)
     OR NOT public.has_permission(_business_id,'expenses.view')
     OR NOT public.has_permission(_business_id,'expenses.edit') THEN
    RAISE EXCEPTION 'Active service reminder not found or edit permission denied' USING ERRCODE='42501';
  END IF;

  v_action_code:=CASE _operation WHEN 'edit' THEN 'vehicle_service_schedule_edit' ELSE 'vehicle_service_schedule_cancel' END;
  SELECT * INTO action_row FROM public.record_change_action_registry
  WHERE scope_kind='business' AND domain_code='vehicles'
    AND action_code=v_action_code
    AND operation=_operation AND is_active;
  IF NOT FOUND THEN RAISE EXCEPTION 'Service reminder approval action is not active'; END IF;

  IF _operation='edit' THEN
    IF _proposed IS NULL OR jsonb_typeof(_proposed)<>'object' OR _proposed='{}'::jsonb
       OR EXISTS(SELECT 1 FROM jsonb_object_keys(_proposed) k
         WHERE k NOT IN ('service_name','last_service_date','last_service_odometer','due_date','due_odometer','interval_days','interval_km','notes')) THEN
      RAISE EXCEPTION 'Service reminder edit contains unsupported or empty fields';
    END IF;
    IF _proposed ? 'service_name' AND
      (jsonb_typeof(_proposed->'service_name')<>'string' OR char_length(btrim(_proposed->>'service_name')) NOT BETWEEN 2 AND 80) THEN
      RAISE EXCEPTION 'Service name must contain 2 to 80 characters';
    END IF;
    IF _proposed ? 'last_service_date' AND jsonb_typeof(_proposed->'last_service_date') NOT IN ('string','null') THEN RAISE EXCEPTION 'Last service date is invalid'; END IF;
    IF _proposed ? 'due_date' AND jsonb_typeof(_proposed->'due_date') NOT IN ('string','null') THEN RAISE EXCEPTION 'Due date is invalid'; END IF;
    IF _proposed ? 'last_service_odometer' AND jsonb_typeof(_proposed->'last_service_odometer') NOT IN ('number','null') THEN RAISE EXCEPTION 'Last service odometer is invalid'; END IF;
    IF _proposed ? 'due_odometer' AND jsonb_typeof(_proposed->'due_odometer') NOT IN ('number','null') THEN RAISE EXCEPTION 'Due odometer is invalid'; END IF;
    IF _proposed ? 'interval_days' AND jsonb_typeof(_proposed->'interval_days') NOT IN ('number','null') THEN RAISE EXCEPTION 'Interval days is invalid'; END IF;
    IF _proposed ? 'interval_km' AND jsonb_typeof(_proposed->'interval_km') NOT IN ('number','null') THEN RAISE EXCEPTION 'Interval km is invalid'; END IF;
    IF _proposed ? 'notes' AND (jsonb_typeof(_proposed->'notes') NOT IN ('string','null') OR char_length(coalesce(_proposed->>'notes',''))>1000) THEN RAISE EXCEPTION 'Notes are invalid'; END IF;
  ELSIF _proposed IS NOT NULL THEN
    RAISE EXCEPTION 'Cancellation cannot contain an edit payload';
  END IF;

  SELECT * INTO existing_request FROM public.record_change_requests
  WHERE scope_kind='business' AND business_id=_business_id
    AND requested_by=auth.uid() AND idempotency_key=_idempotency_key;
  IF FOUND THEN
    IF existing_request.source_record_id<>_schedule_id
       OR existing_request.operation<>_operation
       OR existing_request.action_id<>action_row.id
       OR existing_request.proposed_snapshot IS DISTINCT FROM _proposed THEN
      RAISE EXCEPTION 'Idempotency key was already used for a different service reminder change';
    END IF;
    RETURN existing_request.id;
  END IF;

  INSERT INTO public.record_change_requests(
    scope_kind,business_id,branch_id,action_id,source_record_id,source_version,
    operation,reason,source_snapshot,proposed_snapshot,requested_by,idempotency_key
  ) VALUES(
    'business',_business_id,schedule_row.branch_id,action_row.id,_schedule_id,
    schedule_row.updated_at::text,_operation,btrim(_reason),to_jsonb(schedule_row),
    _proposed,auth.uid(),_idempotency_key
  ) RETURNING id INTO request_id;
  RETURN request_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.execute_vehicle_service_schedule_change(
  _request_id uuid,_idempotency_key text
) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $function$
DECLARE
  req public.record_change_requests%ROWTYPE;
  action_row public.record_change_action_registry%ROWTYPE;
  decision_row public.record_change_decisions%ROWTYPE;
  schedule_row public.vehicle_service_schedules%ROWTYPE;
  prior_execution public.record_change_executions%ROWTYPE;
  execution_id uuid;
  next_version text;
  expected_handler text;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication is required' USING ERRCODE='42501'; END IF;
  IF _idempotency_key IS NULL OR char_length(_idempotency_key) NOT BETWEEN 8 AND 160 THEN RAISE EXCEPTION 'A valid execution idempotency key is required'; END IF;
  SELECT * INTO req FROM public.record_change_requests WHERE id=_request_id FOR UPDATE;
  IF NOT FOUND OR req.scope_kind<>'business' OR req.operation NOT IN ('edit','cancel') THEN
    RAISE EXCEPTION 'Service reminder change request not found';
  END IF;
  SELECT * INTO prior_execution FROM public.record_change_executions
  WHERE request_id=_request_id AND idempotency_key=_idempotency_key;
  IF FOUND THEN RETURN prior_execution.id; END IF;
  SELECT * INTO decision_row FROM public.record_change_decisions
  WHERE request_id=_request_id AND decision='approved' ORDER BY created_at DESC LIMIT 1;
  IF NOT FOUND OR decision_row.actor_id<>auth.uid() THEN
    RAISE EXCEPTION 'The approving authority must execute this service reminder change' USING ERRCODE='42501';
  END IF;
  SELECT * INTO action_row FROM public.record_change_action_registry WHERE id=req.action_id;
  expected_handler:=CASE action_row.action_code
    WHEN 'vehicle_service_schedule_edit' THEN 'vehicles.service_schedule.edit'
    WHEN 'vehicle_service_schedule_cancel' THEN 'vehicles.service_schedule.cancel' ELSE NULL END;
  IF NOT FOUND OR NOT action_row.is_active OR action_row.domain_code<>'vehicles'
     OR action_row.handler_key IS DISTINCT FROM expected_handler
     OR action_row.permission_key<>'expenses.edit'
     OR action_row.operation<>req.operation THEN
    RAISE EXCEPTION 'Service reminder approval handler is not active or permission mapping changed' USING ERRCODE='42501';
  END IF;
  IF COALESCE(public.business_role_rank(req.business_id,auth.uid()),0)<80
     OR NOT public.has_permission(req.business_id,'expenses.edit')
     OR req.branch_id IS NULL OR NOT public.can_access_branch(req.business_id,req.branch_id) THEN
    RAISE EXCEPTION 'Current authority lacks edit permission or source branch access' USING ERRCODE='42501';
  END IF;

  SELECT * INTO schedule_row FROM public.vehicle_service_schedules
  WHERE id=req.source_record_id AND business_id=req.business_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Service reminder no longer exists'; END IF;
  IF schedule_row.updated_at::text<>req.source_version OR schedule_row.status<>'active' THEN
    INSERT INTO public.record_change_executions(request_id,decision_id,handler_key,outcome,
      source_version_before,failure_code,failure_detail,idempotency_key,executed_by)
    VALUES(req.id,decision_row.id,expected_handler,'stale',schedule_row.updated_at::text,
      'stale_source','The service reminder changed after this request. Submit a new request.',
      _idempotency_key,auth.uid()) RETURNING id INTO execution_id;
    RETURN execution_id;
  END IF;

  INSERT INTO record_change_private.vehicle_service_schedule_execution_context(
    backend_pid,transaction_id,schedule_id,request_id,actor_id,operation
  ) VALUES(pg_backend_pid(),txid_current(),schedule_row.id,req.id,auth.uid(),
    CASE req.operation WHEN 'edit' THEN 'approved_edit' ELSE 'approved_cancel' END);

  IF req.operation='edit' THEN
    UPDATE public.vehicle_service_schedules SET
      service_name=CASE WHEN req.proposed_snapshot ? 'service_name' THEN btrim(req.proposed_snapshot->>'service_name') ELSE service_name END,
      last_service_date=CASE WHEN req.proposed_snapshot ? 'last_service_date' THEN (req.proposed_snapshot->>'last_service_date')::date ELSE last_service_date END,
      last_service_odometer=CASE WHEN req.proposed_snapshot ? 'last_service_odometer' THEN (req.proposed_snapshot->>'last_service_odometer')::numeric ELSE last_service_odometer END,
      due_date=CASE WHEN req.proposed_snapshot ? 'due_date' THEN (req.proposed_snapshot->>'due_date')::date ELSE due_date END,
      due_odometer=CASE WHEN req.proposed_snapshot ? 'due_odometer' THEN (req.proposed_snapshot->>'due_odometer')::numeric ELSE due_odometer END,
      interval_days=CASE WHEN req.proposed_snapshot ? 'interval_days' THEN (req.proposed_snapshot->>'interval_days')::integer ELSE interval_days END,
      interval_km=CASE WHEN req.proposed_snapshot ? 'interval_km' THEN (req.proposed_snapshot->>'interval_km')::numeric ELSE interval_km END,
      notes=CASE WHEN req.proposed_snapshot ? 'notes' THEN req.proposed_snapshot->>'notes' ELSE notes END,
      updated_at=clock_timestamp()
    WHERE id=schedule_row.id AND business_id=req.business_id
    RETURNING updated_at::text INTO next_version;
  ELSE
    UPDATE public.vehicle_service_schedules SET status='cancelled',updated_at=clock_timestamp()
    WHERE id=schedule_row.id AND business_id=req.business_id AND status='active'
    RETURNING updated_at::text INTO next_version;
  END IF;
  IF next_version IS NULL THEN RAISE EXCEPTION 'Approved service reminder change could not be applied'; END IF;

  DELETE FROM record_change_private.vehicle_service_schedule_execution_context
  WHERE backend_pid=pg_backend_pid() AND transaction_id=txid_current()
    AND schedule_id=schedule_row.id AND request_id=req.id AND actor_id=auth.uid();

  INSERT INTO public.record_change_executions(request_id,decision_id,handler_key,outcome,
    source_version_before,source_version_after,result_record_id,idempotency_key,executed_by)
  VALUES(req.id,decision_row.id,expected_handler,'executed',schedule_row.updated_at::text,
    next_version,schedule_row.id,_idempotency_key,auth.uid()) RETURNING id INTO execution_id;
  RETURN execution_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.list_vehicle_service_schedule_change_requests(_business_id uuid)
RETURNS TABLE(
  request_id uuid,source_record_id uuid,action_code text,operation text,reason text,
  source_snapshot jsonb,proposed_snapshot jsonb,requested_by uuid,requested_at timestamptz,
  decision text,decision_reason text,decided_by uuid,decided_at timestamptz,
  execution_id uuid,execution_outcome text,executed_at timestamptz
)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $function$
DECLARE actor_rank smallint;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication is required' USING ERRCODE='42501'; END IF;
  actor_rank:=COALESCE(public.business_role_rank(_business_id,auth.uid()),0);
  IF actor_rank<=0 OR NOT public.has_permission(_business_id,'expenses.view') THEN
    RAISE EXCEPTION 'Vehicle view permission is required' USING ERRCODE='42501';
  END IF;
  RETURN QUERY
  SELECT r.id,r.source_record_id,a.action_code,r.operation,r.reason,r.source_snapshot,r.proposed_snapshot,
    r.requested_by,r.created_at,COALESCE(d.decision,'pending'::text),d.decision_reason,d.actor_id,d.created_at,
    e.id,e.outcome,e.created_at
  FROM public.record_change_requests r
  JOIN public.record_change_action_registry a ON a.id=r.action_id
  LEFT JOIN LATERAL(SELECT x.decision,x.decision_reason,x.actor_id,x.created_at
    FROM public.record_change_decisions x WHERE x.request_id=r.id ORDER BY x.created_at DESC,x.id DESC LIMIT 1)d ON true
  LEFT JOIN LATERAL(SELECT x.id,x.outcome,x.created_at
    FROM public.record_change_executions x WHERE x.request_id=r.id ORDER BY x.created_at DESC,x.id DESC LIMIT 1)e ON true
  WHERE r.scope_kind='business' AND r.business_id=_business_id
    AND a.domain_code='vehicles' AND a.action_code IN ('vehicle_service_schedule_edit','vehicle_service_schedule_cancel')
    AND (r.requested_by=auth.uid() OR actor_rank>=50)
    AND r.branch_id IS NOT NULL AND public.can_access_branch(_business_id,r.branch_id)
  ORDER BY r.created_at DESC,r.id DESC LIMIT 200;
END;
$function$;

CREATE OR REPLACE FUNCTION public.can_read_record_change_request(_request_id uuid)
RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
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
    IF actor_rank<=0 OR (req.requested_by<>auth.uid() AND actor_rank<50)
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
    ELSIF action_row.domain_code='quotations' THEN
      RETURN public.has_permission(req.business_id,'sales.view')
        AND public.can_access_branch(req.business_id,req.branch_id);
    ELSIF action_row.domain_code='vehicles' THEN
      IF action_row.action_code IN ('vehicle_edit','vehicle_deactivate') THEN
        RETURN EXISTS (SELECT 1 FROM public.vehicle_records v WHERE v.id=req.source_record_id
          AND v.business_id=req.business_id AND v.branch_id=req.branch_id
          AND public.has_permission(req.business_id,'expenses.view')
          AND public.can_access_branch(req.business_id,v.branch_id));
      ELSIF action_row.action_code IN ('driver_edit','driver_deactivate') THEN
        RETURN req.branch_id IS NULL AND EXISTS (SELECT 1 FROM public.vehicle_drivers d
          WHERE d.id=req.source_record_id AND d.business_id=req.business_id)
          AND public.has_permission(req.business_id,'expenses.view');
      ELSIF action_row.action_code IN ('vehicle_service_schedule_edit','vehicle_service_schedule_cancel') THEN
        RETURN EXISTS (SELECT 1 FROM public.vehicle_service_schedules s
          WHERE s.id=req.source_record_id AND s.business_id=req.business_id
            AND s.branch_id=req.branch_id
            AND public.has_permission(req.business_id,'expenses.view')
            AND public.can_access_branch(req.business_id,s.branch_id));
      END IF;
      RETURN false;
    ELSIF action_row.domain_code='vehicle_financials' THEN
      RETURN req.branch_id IS NOT NULL AND public.has_permission(req.business_id,'expenses.view')
        AND public.can_access_branch(req.business_id,req.branch_id)
        AND (
          (action_row.action_code IN ('activity_edit','activity_void') AND EXISTS (
            SELECT 1 FROM public.vehicle_activity_logs a JOIN public.vehicle_records v
              ON v.business_id=a.business_id AND v.id=a.vehicle_id
            WHERE a.id=req.source_record_id AND a.business_id=req.business_id AND v.branch_id=req.branch_id))
          OR (action_row.action_code IN ('loan_edit','loan_void') AND EXISTS (
            SELECT 1 FROM public.vehicle_loans l JOIN public.vehicle_records v
              ON v.business_id=l.business_id AND v.id=l.vehicle_id
            WHERE l.id=req.source_record_id AND l.business_id=req.business_id AND v.branch_id=req.branch_id))
          OR (action_row.action_code IN ('emi_edit','emi_void') AND EXISTS (
            SELECT 1 FROM public.vehicle_loan_payments p JOIN public.vehicle_loans l
              ON l.business_id=p.business_id AND l.id=p.loan_id
            JOIN public.vehicle_records v ON v.business_id=l.business_id AND v.id=l.vehicle_id
            WHERE p.id=req.source_record_id AND p.business_id=req.business_id AND v.branch_id=req.branch_id))
        );
    END IF;
    RETURN false;
  ELSIF req.scope_kind='rental_workspace' THEN
    IF NOT rental_private.is_member(req.workspace_id) THEN RETURN false; END IF;
    RETURN req.requested_by=auth.uid() OR rental_private.has_role(req.workspace_id,'accountant');
  END IF;
  RETURN false;
END;
$function$;
REVOKE ALL ON FUNCTION public.can_read_record_change_request(uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.can_read_record_change_request(uuid) TO authenticated;

REVOKE ALL ON FUNCTION public.guard_vehicle_service_schedule_approved_update() FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.request_vehicle_service_schedule_change(uuid,uuid,text,jsonb,text,text) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.execute_vehicle_service_schedule_change(uuid,text) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.list_vehicle_service_schedule_change_requests(uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.request_vehicle_service_schedule_change(uuid,uuid,text,jsonb,text,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.execute_vehicle_service_schedule_change(uuid,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.list_vehicle_service_schedule_change_requests(uuid) TO authenticated;

COMMENT ON FUNCTION public.guard_vehicle_service_schedule_approved_update() IS
  'Blocks direct service reminder mutation; only the typed authority-approved executor may edit or cancel an active reminder.';
COMMIT;
