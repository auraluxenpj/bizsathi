-- 0190: staged approval adapter for vehicle masters and business-scoped drivers.
-- Actions intentionally remain inactive until the Vehicle Management UI is migrated.
-- Vehicle activity/loan/EMI corrections are excluded here: posted financial records
-- require explicit voucher reversal/replacement adapters, never direct mutation.
BEGIN;

CREATE TABLE IF NOT EXISTS record_change_private.vehicle_change_execution_context (
  backend_pid integer NOT NULL,
  transaction_id bigint NOT NULL,
  record_kind text NOT NULL CHECK (record_kind IN ('vehicle','driver')),
  record_id uuid NOT NULL,
  operation text NOT NULL CHECK (operation IN ('approved_edit','approved_deactivate')),
  request_id uuid NOT NULL,
  actor_id uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY (backend_pid,transaction_id,record_kind,record_id)
);
REVOKE ALL ON record_change_private.vehicle_change_execution_context FROM PUBLIC,anon,authenticated;

-- Explicit private capability for the trusted odometer roll-up trigger. This
-- avoids relying on trigger-depth heuristics while keeping client UPDATE revoked.
CREATE TABLE IF NOT EXISTS record_change_private.vehicle_odometer_rollup_context (
  backend_pid integer NOT NULL,
  transaction_id bigint NOT NULL,
  vehicle_id uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY (backend_pid,transaction_id,vehicle_id)
);
REVOKE ALL ON record_change_private.vehicle_odometer_rollup_context FROM PUBLIC,anon,authenticated;

CREATE OR REPLACE FUNCTION public.sync_vehicle_current_odometer()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $odometer$
DECLARE context_rows integer;
BEGIN
  IF NEW.odometer IS NULL THEN RETURN NEW; END IF;

  INSERT INTO record_change_private.vehicle_odometer_rollup_context
    (backend_pid,transaction_id,vehicle_id)
  SELECT pg_backend_pid(),txid_current(),v.id
  FROM public.vehicle_records v
  WHERE v.business_id=NEW.business_id AND v.id=NEW.vehicle_id
    AND v.current_odometer<NEW.odometer
  ON CONFLICT (backend_pid,transaction_id,vehicle_id) DO NOTHING;
  GET DIAGNOSTICS context_rows=ROW_COUNT;
  RAISE NOTICE 'odometer capability insert rows=%, pid=%, txid=%, vehicle=%',
    context_rows,pg_backend_pid(),txid_current(),NEW.vehicle_id;

  UPDATE public.vehicle_records
  SET current_odometer=NEW.odometer,updated_at=now()
  WHERE business_id=NEW.business_id AND id=NEW.vehicle_id
    AND current_odometer<NEW.odometer;

  DELETE FROM record_change_private.vehicle_odometer_rollup_context
  WHERE backend_pid=pg_backend_pid() AND transaction_id=txid_current()
    AND vehicle_id=NEW.vehicle_id;
  RETURN NEW;
END
$odometer$;
REVOKE ALL ON FUNCTION public.sync_vehicle_current_odometer() FROM PUBLIC,anon,authenticated;

INSERT INTO public.record_change_action_registry
  (scope_kind,domain_code,action_code,operation,handler_key,payload_version,permission_key,is_active)
VALUES
  ('business','vehicles','vehicle_edit','edit','vehicles.vehicle.edit',1,'expenses.edit',false),
  ('business','vehicles','vehicle_deactivate','delete','vehicles.vehicle.deactivate',1,'expenses.edit',false),
  ('business','vehicles','driver_edit','edit','vehicles.driver.edit',1,'expenses.edit',false),
  ('business','vehicles','driver_deactivate','delete','vehicles.driver.deactivate',1,'expenses.edit',false)
ON CONFLICT (scope_kind,domain_code,action_code) DO NOTHING;

CREATE OR REPLACE FUNCTION public.guard_vehicle_record_change_request_insert()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $function$
DECLARE
  action_row public.record_change_action_registry%ROWTYPE;
  vehicle_row public.vehicle_records%ROWTYPE;
  driver_row public.vehicle_drivers%ROWTYPE;
  expected_action text;
BEGIN
  SELECT * INTO action_row FROM public.record_change_action_registry WHERE id=NEW.action_id;
  IF NOT FOUND OR action_row.domain_code<>'vehicles' THEN RETURN NEW; END IF;
  IF NEW.scope_kind<>'business' OR NEW.operation NOT IN ('edit','delete') THEN
    RAISE EXCEPTION 'Vehicle record changes support business-scoped edit or approved deactivation only';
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
  ELSE
    RAISE EXCEPTION 'Unknown vehicle approval action';
  END IF;
  IF action_row.action_code<>expected_action THEN
    RAISE EXCEPTION 'Vehicle action does not match source type and operation' USING ERRCODE='42501';
  END IF;
  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS record_change_vehicle_request_source ON public.record_change_requests;
CREATE TRIGGER record_change_vehicle_request_source
BEFORE INSERT ON public.record_change_requests
FOR EACH ROW EXECUTE FUNCTION public.guard_vehicle_record_change_request_insert();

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
    ELSIF action_row.domain_code='quotations' THEN
      RETURN public.has_permission(req.business_id,'sales.view')
        AND public.can_access_branch(req.business_id,req.branch_id);
    ELSIF action_row.domain_code='vehicles' THEN
      IF action_row.action_code IN ('vehicle_edit','vehicle_deactivate') THEN
        RETURN EXISTS (
          SELECT 1 FROM public.vehicle_records v
          WHERE v.id=req.source_record_id AND v.business_id=req.business_id
            AND v.branch_id=req.branch_id
            AND public.has_permission(req.business_id,'expenses.view')
            AND public.can_access_branch(req.business_id,v.branch_id)
        );
      ELSIF action_row.action_code IN ('driver_edit','driver_deactivate') THEN
        RETURN req.branch_id IS NULL
          AND EXISTS (SELECT 1 FROM public.vehicle_drivers d
            WHERE d.id=req.source_record_id AND d.business_id=req.business_id)
          AND public.has_permission(req.business_id,'expenses.view');
      END IF;
      RETURN false;
    END IF;
    RETURN false;
  ELSIF req.scope_kind='rental_workspace' THEN
    IF NOT rental_private.is_member(req.workspace_id) THEN RETURN false; END IF;
    RETURN req.requested_by=auth.uid()
      OR rental_private.has_role(req.workspace_id,'accountant');
  END IF;
  RETURN false;
END;
$function$;
REVOKE ALL ON FUNCTION public.can_read_record_change_request(uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.can_read_record_change_request(uuid) TO authenticated;

CREATE OR REPLACE FUNCTION public.guard_vehicle_record_approved_update()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $function$
DECLARE
  capability record;
  odometer_context_exists boolean;
  req public.record_change_requests%ROWTYPE;
  decision_row public.record_change_decisions%ROWTYPE;
BEGIN
  SELECT * INTO capability FROM record_change_private.vehicle_change_execution_context c
  WHERE c.backend_pid=pg_backend_pid() AND c.transaction_id=txid_current()
    AND c.record_kind='vehicle' AND c.record_id=OLD.id AND c.actor_id=auth.uid();
  IF NOT FOUND THEN
    -- The only non-approval write is the existing odometer roll-up trigger.
    SELECT EXISTS (
      SELECT 1 FROM record_change_private.vehicle_odometer_rollup_context c
      WHERE c.backend_pid=pg_backend_pid() AND c.transaction_id=txid_current()
        AND c.vehicle_id=OLD.id
    ) INTO odometer_context_exists;
    RAISE NOTICE 'odometer guard context exists=%, pid=%, txid=%, vehicle=%',
      odometer_context_exists,pg_backend_pid(),txid_current(),OLD.id;
    IF odometer_context_exists
       AND NEW.id=OLD.id AND NEW.business_id=OLD.business_id AND NEW.branch_id=OLD.branch_id
       AND NEW.registration_number=OLD.registration_number AND NEW.make_model=OLD.make_model
       AND NEW.vehicle_type=OLD.vehicle_type AND NEW.energy_type=OLD.energy_type
       AND NEW.purchase_date IS NOT DISTINCT FROM OLD.purchase_date
       AND NEW.opening_odometer=OLD.opening_odometer
       AND NEW.current_odometer>OLD.current_odometer
       AND NEW.status=OLD.status AND NEW.notes IS NOT DISTINCT FROM OLD.notes
       AND NEW.created_by=OLD.created_by AND NEW.created_at=OLD.created_at
       AND NEW.updated_at>=OLD.updated_at THEN
      RETURN NEW;
    END IF;
    RAISE EXCEPTION 'Vehicle master changes require approved record-change execution'
      USING ERRCODE='42501';
  END IF;
  SELECT * INTO req FROM public.record_change_requests WHERE id=capability.request_id;
  SELECT * INTO decision_row FROM public.record_change_decisions
    WHERE request_id=capability.request_id AND decision='approved';
  IF NOT FOUND OR req.source_record_id<>OLD.id OR req.business_id<>OLD.business_id
     OR req.requested_by IS NULL OR decision_row.actor_id<>auth.uid()
     OR req.source_version<>OLD.updated_at::text THEN
    RAISE EXCEPTION 'Matching approved vehicle request and current source version are required' USING ERRCODE='42501';
  END IF;
  IF NEW.id<>OLD.id OR NEW.business_id<>OLD.business_id OR NEW.branch_id<>OLD.branch_id
     OR NEW.created_by<>OLD.created_by OR NEW.created_at<>OLD.created_at
     OR NEW.opening_odometer<>OLD.opening_odometer
     OR NEW.current_odometer<>OLD.current_odometer THEN
    RAISE EXCEPTION 'Vehicle identity, branch, creator and odometer history are immutable';
  END IF;
  IF capability.operation='approved_deactivate' THEN
    IF NEW.status<>'inactive' OR NEW.registration_number<>OLD.registration_number
       OR NEW.make_model<>OLD.make_model OR NEW.vehicle_type<>OLD.vehicle_type
       OR NEW.energy_type<>OLD.energy_type OR NEW.purchase_date IS DISTINCT FROM OLD.purchase_date
       OR NEW.notes IS DISTINCT FROM OLD.notes THEN
      RAISE EXCEPTION 'Vehicle deactivation may only set inactive status';
    END IF;
  ELSIF capability.operation<>'approved_edit' THEN
    RAISE EXCEPTION 'Invalid vehicle change capability' USING ERRCODE='42501';
  END IF;
  RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.guard_driver_record_approved_update()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $function$
DECLARE
  capability record;
  req public.record_change_requests%ROWTYPE;
  decision_row public.record_change_decisions%ROWTYPE;
BEGIN
  SELECT * INTO capability FROM record_change_private.vehicle_change_execution_context c
  WHERE c.backend_pid=pg_backend_pid() AND c.transaction_id=txid_current()
    AND c.record_kind='driver' AND c.record_id=OLD.id AND c.actor_id=auth.uid();
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Driver changes require approved record-change execution' USING ERRCODE='42501';
  END IF;
  SELECT * INTO req FROM public.record_change_requests WHERE id=capability.request_id;
  SELECT * INTO decision_row FROM public.record_change_decisions
    WHERE request_id=capability.request_id AND decision='approved';
  IF NOT FOUND OR req.source_record_id<>OLD.id OR req.business_id<>OLD.business_id
     OR decision_row.actor_id<>auth.uid() OR req.source_version<>OLD.updated_at::text THEN
    RAISE EXCEPTION 'Matching approved driver request and current source version are required' USING ERRCODE='42501';
  END IF;
  IF NEW.id<>OLD.id OR NEW.business_id<>OLD.business_id
     OR NEW.created_by<>OLD.created_by OR NEW.created_at<>OLD.created_at THEN
    RAISE EXCEPTION 'Driver identity, business, creator and creation history are immutable';
  END IF;
  IF capability.operation='approved_deactivate' THEN
    IF NEW.status<>'inactive' OR NEW.full_name<>OLD.full_name
       OR NEW.phone IS DISTINCT FROM OLD.phone
       OR NEW.licence_number IS DISTINCT FROM OLD.licence_number
       OR NEW.licence_expiry IS DISTINCT FROM OLD.licence_expiry
       OR NEW.notes IS DISTINCT FROM OLD.notes THEN
      RAISE EXCEPTION 'Driver deactivation may only set inactive status';
    END IF;
  ELSIF capability.operation<>'approved_edit' THEN
    RAISE EXCEPTION 'Invalid driver change capability' USING ERRCODE='42501';
  END IF;
  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS vehicle_records_approved_update ON public.vehicle_records;
CREATE TRIGGER vehicle_records_approved_update
BEFORE UPDATE ON public.vehicle_records
FOR EACH ROW EXECUTE FUNCTION public.guard_vehicle_record_approved_update();
DROP TRIGGER IF EXISTS vehicle_drivers_approved_update ON public.vehicle_drivers;
CREATE TRIGGER vehicle_drivers_approved_update
BEFORE UPDATE ON public.vehicle_drivers
FOR EACH ROW EXECUTE FUNCTION public.guard_driver_record_approved_update();

CREATE OR REPLACE FUNCTION public.request_vehicle_record_change(
  _business_id uuid,_record_kind text,_record_id uuid,_operation text,
  _proposed jsonb,_reason text,_idempotency_key text
) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $function$
DECLARE
  vehicle_row public.vehicle_records%ROWTYPE;
  driver_row public.vehicle_drivers%ROWTYPE;
  action_row public.record_change_action_registry%ROWTYPE;
  existing_request public.record_change_requests%ROWTYPE;
  v_action_code text;
  source_snapshot jsonb;
  source_version text;
  source_branch uuid;
  request_id uuid;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication is required' USING ERRCODE='42501'; END IF;
  IF _record_kind NOT IN ('vehicle','driver') OR _operation NOT IN ('edit','delete') THEN
    RAISE EXCEPTION 'Vehicle approval supports vehicle/driver edit or approved deactivation only';
  END IF;
  IF _reason IS NULL OR char_length(btrim(_reason)) NOT BETWEEN 3 AND 1000 THEN RAISE EXCEPTION 'A reason between 3 and 1000 characters is required'; END IF;
  IF _idempotency_key IS NULL OR char_length(_idempotency_key) NOT BETWEEN 8 AND 160 THEN RAISE EXCEPTION 'A valid idempotency key is required'; END IF;

  IF _record_kind='vehicle' THEN
    SELECT * INTO vehicle_row FROM public.vehicle_records
    WHERE id=_record_id AND business_id=_business_id FOR UPDATE;
    IF NOT FOUND OR NOT public.can_access_branch(_business_id,vehicle_row.branch_id)
       OR NOT public.has_permission(_business_id,'expenses.view') THEN
      RAISE EXCEPTION 'Vehicle not found or branch view access denied' USING ERRCODE='42501';
    END IF;
    source_snapshot:=to_jsonb(vehicle_row);
    source_version:=vehicle_row.updated_at::text;
    source_branch:=vehicle_row.branch_id;
    v_action_code:=CASE _operation WHEN 'edit' THEN 'vehicle_edit' ELSE 'vehicle_deactivate' END;
    IF _operation='edit' THEN
      IF _proposed IS NULL OR jsonb_typeof(_proposed)<>'object' OR _proposed='{}'::jsonb
         OR EXISTS(SELECT 1 FROM jsonb_object_keys(_proposed) k
           WHERE k NOT IN ('registration_number','make_model','vehicle_type','energy_type','purchase_date','notes')) THEN
        RAISE EXCEPTION 'Vehicle edit contains unsupported or empty fields';
      END IF;
      IF _proposed ? 'registration_number' AND
        (jsonb_typeof(_proposed->'registration_number')<>'string' OR char_length(btrim(_proposed->>'registration_number')) NOT BETWEEN 2 AND 30) THEN RAISE EXCEPTION 'Vehicle registration number is invalid'; END IF;
      IF _proposed ? 'make_model' AND
        (jsonb_typeof(_proposed->'make_model')<>'string' OR char_length(btrim(_proposed->>'make_model')) NOT BETWEEN 1 AND 120) THEN RAISE EXCEPTION 'Vehicle make/model is invalid'; END IF;
      IF _proposed ? 'vehicle_type' AND (_proposed->>'vehicle_type') NOT IN ('car','motorcycle','scooter','van','pickup','truck','other') THEN RAISE EXCEPTION 'Vehicle type is invalid'; END IF;
      IF _proposed ? 'energy_type' AND (_proposed->>'energy_type') NOT IN ('petrol','diesel','electric','hybrid','cng','other') THEN RAISE EXCEPTION 'Vehicle energy type is invalid'; END IF;
      IF _proposed ? 'purchase_date' AND jsonb_typeof(_proposed->'purchase_date') NOT IN ('string','null') THEN RAISE EXCEPTION 'Vehicle purchase date is invalid'; END IF;
      IF _proposed ? 'notes' AND (jsonb_typeof(_proposed->'notes') NOT IN ('string','null') OR char_length(coalesce(_proposed->>'notes',''))>1000) THEN RAISE EXCEPTION 'Vehicle notes are invalid'; END IF;
    ELSIF _proposed IS NOT NULL THEN RAISE EXCEPTION 'Vehicle deactivation cannot contain an edit payload';
    END IF;
  ELSE
    SELECT * INTO driver_row FROM public.vehicle_drivers
    WHERE id=_record_id AND business_id=_business_id FOR UPDATE;
    IF NOT FOUND OR NOT public.has_permission(_business_id,'expenses.view') THEN
      RAISE EXCEPTION 'Driver not found or business view access denied' USING ERRCODE='42501';
    END IF;
    source_snapshot:=to_jsonb(driver_row);
    source_version:=driver_row.updated_at::text;
    source_branch:=NULL;
    v_action_code:=CASE _operation WHEN 'edit' THEN 'driver_edit' ELSE 'driver_deactivate' END;
    IF _operation='edit' THEN
      IF _proposed IS NULL OR jsonb_typeof(_proposed)<>'object' OR _proposed='{}'::jsonb
         OR EXISTS(SELECT 1 FROM jsonb_object_keys(_proposed) k
           WHERE k NOT IN ('full_name','phone','licence_number','licence_expiry','notes')) THEN
        RAISE EXCEPTION 'Driver edit contains unsupported or empty fields';
      END IF;
      IF _proposed ? 'full_name' AND (jsonb_typeof(_proposed->'full_name')<>'string' OR char_length(btrim(_proposed->>'full_name')) NOT BETWEEN 1 AND 120) THEN RAISE EXCEPTION 'Driver name is invalid'; END IF;
      IF _proposed ? 'phone' AND (jsonb_typeof(_proposed->'phone') NOT IN ('string','null') OR char_length(coalesce(_proposed->>'phone',''))>30) THEN RAISE EXCEPTION 'Driver phone is invalid'; END IF;
      IF _proposed ? 'licence_number' AND (jsonb_typeof(_proposed->'licence_number') NOT IN ('string','null') OR char_length(coalesce(_proposed->>'licence_number',''))>60) THEN RAISE EXCEPTION 'Driver licence number is invalid'; END IF;
      IF _proposed ? 'licence_expiry' AND jsonb_typeof(_proposed->'licence_expiry') NOT IN ('string','null') THEN RAISE EXCEPTION 'Driver licence expiry is invalid'; END IF;
      IF _proposed ? 'notes' AND (jsonb_typeof(_proposed->'notes') NOT IN ('string','null') OR char_length(coalesce(_proposed->>'notes',''))>1000) THEN RAISE EXCEPTION 'Driver notes are invalid'; END IF;
    ELSIF _proposed IS NOT NULL THEN RAISE EXCEPTION 'Driver deactivation cannot contain an edit payload';
    END IF;
  END IF;

  SELECT * INTO action_row FROM public.record_change_action_registry
  WHERE scope_kind='business' AND domain_code='vehicles'
    AND action_code=v_action_code AND operation=_operation AND is_active;
  IF NOT FOUND THEN RAISE EXCEPTION 'Vehicle approval action is not active; the UI migration is not complete'; END IF;

  SELECT * INTO existing_request FROM public.record_change_requests
  WHERE scope_kind='business' AND business_id=_business_id
    AND requested_by=auth.uid() AND idempotency_key=_idempotency_key;
  IF FOUND THEN
    IF existing_request.source_record_id<>_record_id OR existing_request.operation<>_operation
       OR existing_request.action_id<>action_row.id
       OR existing_request.proposed_snapshot IS DISTINCT FROM _proposed THEN
      RAISE EXCEPTION 'Idempotency key was already used for a different vehicle record change';
    END IF;
    RETURN existing_request.id;
  END IF;

  INSERT INTO public.record_change_requests(
    scope_kind,business_id,branch_id,action_id,source_record_id,source_version,
    operation,reason,source_snapshot,proposed_snapshot,requested_by,idempotency_key
  ) VALUES(
    'business',_business_id,source_branch,action_row.id,_record_id,source_version,
    _operation,btrim(_reason),source_snapshot,_proposed,auth.uid(),_idempotency_key
  ) RETURNING id INTO request_id;
  RETURN request_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.execute_vehicle_record_change(_request_id uuid,_idempotency_key text)
RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $function$
DECLARE
  req public.record_change_requests%ROWTYPE;
  action_row public.record_change_action_registry%ROWTYPE;
  decision_row public.record_change_decisions%ROWTYPE;
  vehicle_row public.vehicle_records%ROWTYPE;
  driver_row public.vehicle_drivers%ROWTYPE;
  prior_execution public.record_change_executions%ROWTYPE;
  execution_id uuid;
  next_version text;
  kind text;
  expected_handler text;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication is required' USING ERRCODE='42501'; END IF;
  IF _idempotency_key IS NULL OR char_length(_idempotency_key) NOT BETWEEN 8 AND 160 THEN RAISE EXCEPTION 'A valid execution idempotency key is required'; END IF;
  SELECT * INTO req FROM public.record_change_requests WHERE id=_request_id FOR UPDATE;
  IF NOT FOUND OR req.scope_kind<>'business' OR req.operation NOT IN ('edit','delete') THEN RAISE EXCEPTION 'Vehicle record-change request not found'; END IF;
  SELECT * INTO prior_execution FROM public.record_change_executions WHERE request_id=_request_id AND idempotency_key=_idempotency_key;
  IF FOUND THEN RETURN prior_execution.id; END IF;
  SELECT * INTO decision_row FROM public.record_change_decisions WHERE request_id=_request_id AND decision='approved' ORDER BY created_at DESC LIMIT 1;
  IF NOT FOUND OR decision_row.actor_id<>auth.uid() THEN RAISE EXCEPTION 'The approving authority must execute this vehicle change' USING ERRCODE='42501'; END IF;
  SELECT * INTO action_row FROM public.record_change_action_registry WHERE id=req.action_id;
  IF NOT FOUND OR NOT action_row.is_active OR action_row.domain_code<>'vehicles'
     OR action_row.operation<>req.operation OR action_row.permission_key<>'expenses.edit'
     OR NOT (
       (action_row.action_code='vehicle_edit' AND action_row.handler_key='vehicles.vehicle.edit')
       OR (action_row.action_code='vehicle_deactivate' AND action_row.handler_key='vehicles.vehicle.deactivate')
       OR (action_row.action_code='driver_edit' AND action_row.handler_key='vehicles.driver.edit')
       OR (action_row.action_code='driver_deactivate' AND action_row.handler_key='vehicles.driver.deactivate')
     ) THEN
    RAISE EXCEPTION 'Vehicle approval handler is not active or permission mapping changed' USING ERRCODE='42501';
  END IF;
  IF COALESCE(public.business_role_rank(req.business_id,auth.uid()),0)<80
     OR NOT public.has_permission(req.business_id,action_row.permission_key)
     OR (req.branch_id IS NOT NULL AND NOT public.can_access_branch(req.business_id,req.branch_id)) THEN
    RAISE EXCEPTION 'Current authority lacks vehicle edit permission or branch access' USING ERRCODE='42501';
  END IF;

  kind:=CASE action_row.action_code WHEN 'vehicle_edit' THEN 'vehicle' WHEN 'vehicle_deactivate' THEN 'vehicle'
    WHEN 'driver_edit' THEN 'driver' WHEN 'driver_deactivate' THEN 'driver' ELSE NULL END;
  expected_handler:=action_row.handler_key;
  IF kind IS NULL THEN RAISE EXCEPTION 'Unknown vehicle change handler'; END IF;

  IF kind='vehicle' THEN
    SELECT * INTO vehicle_row FROM public.vehicle_records
    WHERE id=req.source_record_id AND business_id=req.business_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Vehicle no longer exists'; END IF;
    IF vehicle_row.updated_at::text<>req.source_version THEN
      INSERT INTO public.record_change_executions(request_id,decision_id,handler_key,outcome,source_version_before,
        failure_code,failure_detail,idempotency_key,executed_by)
      VALUES(req.id,decision_row.id,expected_handler,'stale',vehicle_row.updated_at::text,
        'stale_source','The vehicle changed after this request. Submit a new request.',_idempotency_key,auth.uid())
      RETURNING id INTO execution_id;
      RETURN execution_id;
    END IF;
    INSERT INTO record_change_private.vehicle_change_execution_context(
      backend_pid,transaction_id,record_kind,record_id,operation,request_id,actor_id)
    VALUES(pg_backend_pid(),txid_current(),'vehicle',vehicle_row.id,
      CASE req.operation WHEN 'edit' THEN 'approved_edit' ELSE 'approved_deactivate' END,req.id,auth.uid());
    IF req.operation='edit' THEN
      UPDATE public.vehicle_records SET
        registration_number=CASE WHEN req.proposed_snapshot ? 'registration_number' THEN btrim(req.proposed_snapshot->>'registration_number') ELSE registration_number END,
        make_model=CASE WHEN req.proposed_snapshot ? 'make_model' THEN btrim(req.proposed_snapshot->>'make_model') ELSE make_model END,
        vehicle_type=CASE WHEN req.proposed_snapshot ? 'vehicle_type' THEN req.proposed_snapshot->>'vehicle_type' ELSE vehicle_type END,
        energy_type=CASE WHEN req.proposed_snapshot ? 'energy_type' THEN req.proposed_snapshot->>'energy_type' ELSE energy_type END,
        purchase_date=CASE WHEN req.proposed_snapshot ? 'purchase_date' THEN (req.proposed_snapshot->>'purchase_date')::date ELSE purchase_date END,
        notes=CASE WHEN req.proposed_snapshot ? 'notes' THEN req.proposed_snapshot->>'notes' ELSE notes END,
        updated_at=clock_timestamp()
      WHERE id=vehicle_row.id AND business_id=req.business_id RETURNING updated_at::text INTO next_version;
    ELSE
      UPDATE public.vehicle_records SET status='inactive',updated_at=clock_timestamp()
      WHERE id=vehicle_row.id AND business_id=req.business_id AND status<>'inactive'
      RETURNING updated_at::text INTO next_version;
    END IF;
    IF next_version IS NULL THEN RAISE EXCEPTION 'Vehicle is already inactive or the approved change could not be applied'; END IF;
    DELETE FROM record_change_private.vehicle_change_execution_context
    WHERE backend_pid=pg_backend_pid() AND transaction_id=txid_current()
      AND record_kind='vehicle' AND record_id=vehicle_row.id AND request_id=req.id AND actor_id=auth.uid();
    INSERT INTO public.record_change_executions(request_id,decision_id,handler_key,outcome,source_version_before,
      source_version_after,result_record_id,idempotency_key,executed_by)
    VALUES(req.id,decision_row.id,expected_handler,'executed',vehicle_row.updated_at::text,
      next_version,vehicle_row.id,_idempotency_key,auth.uid()) RETURNING id INTO execution_id;
  ELSE
    SELECT * INTO driver_row FROM public.vehicle_drivers
    WHERE id=req.source_record_id AND business_id=req.business_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Driver no longer exists'; END IF;
    IF driver_row.updated_at::text<>req.source_version THEN
      INSERT INTO public.record_change_executions(request_id,decision_id,handler_key,outcome,source_version_before,
        failure_code,failure_detail,idempotency_key,executed_by)
      VALUES(req.id,decision_row.id,expected_handler,'stale',driver_row.updated_at::text,
        'stale_source','The driver changed after this request. Submit a new request.',_idempotency_key,auth.uid())
      RETURNING id INTO execution_id;
      RETURN execution_id;
    END IF;
    INSERT INTO record_change_private.vehicle_change_execution_context(
      backend_pid,transaction_id,record_kind,record_id,operation,request_id,actor_id)
    VALUES(pg_backend_pid(),txid_current(),'driver',driver_row.id,
      CASE req.operation WHEN 'edit' THEN 'approved_edit' ELSE 'approved_deactivate' END,req.id,auth.uid());
    IF req.operation='edit' THEN
      UPDATE public.vehicle_drivers SET
        full_name=CASE WHEN req.proposed_snapshot ? 'full_name' THEN btrim(req.proposed_snapshot->>'full_name') ELSE full_name END,
        phone=CASE WHEN req.proposed_snapshot ? 'phone' THEN req.proposed_snapshot->>'phone' ELSE phone END,
        licence_number=CASE WHEN req.proposed_snapshot ? 'licence_number' THEN req.proposed_snapshot->>'licence_number' ELSE licence_number END,
        licence_expiry=CASE WHEN req.proposed_snapshot ? 'licence_expiry' THEN (req.proposed_snapshot->>'licence_expiry')::date ELSE licence_expiry END,
        notes=CASE WHEN req.proposed_snapshot ? 'notes' THEN req.proposed_snapshot->>'notes' ELSE notes END,
        updated_at=clock_timestamp()
      WHERE id=driver_row.id AND business_id=req.business_id RETURNING updated_at::text INTO next_version;
    ELSE
      UPDATE public.vehicle_drivers SET status='inactive',updated_at=clock_timestamp()
      WHERE id=driver_row.id AND business_id=req.business_id AND status<>'inactive'
      RETURNING updated_at::text INTO next_version;
    END IF;
    IF next_version IS NULL THEN RAISE EXCEPTION 'Driver is already inactive or the approved change could not be applied'; END IF;
    DELETE FROM record_change_private.vehicle_change_execution_context
    WHERE backend_pid=pg_backend_pid() AND transaction_id=txid_current()
      AND record_kind='driver' AND record_id=driver_row.id AND request_id=req.id AND actor_id=auth.uid();
    INSERT INTO public.record_change_executions(request_id,decision_id,handler_key,outcome,source_version_before,
      source_version_after,result_record_id,idempotency_key,executed_by)
    VALUES(req.id,decision_row.id,expected_handler,'executed',driver_row.updated_at::text,
      next_version,driver_row.id,_idempotency_key,auth.uid()) RETURNING id INTO execution_id;
  END IF;
  RETURN execution_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.list_vehicle_record_change_requests(_business_id uuid)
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
  WHERE r.scope_kind='business' AND r.business_id=_business_id AND a.domain_code='vehicles'
    AND (r.requested_by=auth.uid() OR actor_rank>=50)
    AND (r.branch_id IS NULL OR public.can_access_branch(_business_id,r.branch_id))
  ORDER BY r.created_at DESC,r.id DESC LIMIT 200;
END;
$function$;

REVOKE ALL ON FUNCTION public.guard_vehicle_record_change_request_insert() FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.guard_vehicle_record_approved_update() FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.guard_driver_record_approved_update() FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.request_vehicle_record_change(uuid,text,uuid,text,jsonb,text,text) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.execute_vehicle_record_change(uuid,text) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.list_vehicle_record_change_requests(uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.request_vehicle_record_change(uuid,text,uuid,text,jsonb,text,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.execute_vehicle_record_change(uuid,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.list_vehicle_record_change_requests(uuid) TO authenticated;

COMMIT;
