-- 0195: authority-approved corrections for unposted vehicle activity, loans and EMI records.
-- Voucher-linked records remain immutable until the dedicated reversal/replacement adapter is active.
BEGIN;

ALTER TABLE public.vehicle_activity_logs
  ADD COLUMN IF NOT EXISTS updated_at timestamptz NOT NULL DEFAULT now(),
  ADD COLUMN IF NOT EXISTS record_status text NOT NULL DEFAULT 'active'
    CHECK (record_status IN ('active','voided')),
  ADD COLUMN IF NOT EXISTS voided_at timestamptz,
  ADD COLUMN IF NOT EXISTS voided_by uuid REFERENCES auth.users(id) ON DELETE RESTRICT;
ALTER TABLE public.vehicle_loan_payments
  ADD COLUMN IF NOT EXISTS updated_at timestamptz NOT NULL DEFAULT now(),
  ADD COLUMN IF NOT EXISTS record_status text NOT NULL DEFAULT 'active'
    CHECK (record_status IN ('active','voided')),
  ADD COLUMN IF NOT EXISTS voided_at timestamptz,
  ADD COLUMN IF NOT EXISTS voided_by uuid REFERENCES auth.users(id) ON DELETE RESTRICT;
ALTER TABLE public.vehicle_loans
  DROP CONSTRAINT IF EXISTS vehicle_loans_status_check;
ALTER TABLE public.vehicle_loans
  ADD CONSTRAINT vehicle_loans_status_check CHECK (status IN ('active','closed','on_hold','voided')),
  ADD COLUMN IF NOT EXISTS voided_at timestamptz,
  ADD COLUMN IF NOT EXISTS voided_by uuid REFERENCES auth.users(id) ON DELETE RESTRICT;

CREATE TABLE IF NOT EXISTS record_change_private.vehicle_financial_execution_context (
  backend_pid integer NOT NULL,
  transaction_id bigint NOT NULL,
  source_kind text NOT NULL CHECK (source_kind IN ('activity','loan','emi')),
  source_id uuid NOT NULL,
  request_id uuid NOT NULL,
  operation text NOT NULL CHECK (operation IN ('approved_edit','approved_void')),
  actor_id uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY (backend_pid,transaction_id,source_kind,source_id)
);
REVOKE ALL ON record_change_private.vehicle_financial_execution_context FROM PUBLIC,anon,authenticated;

INSERT INTO public.record_change_action_registry
  (scope_kind,domain_code,action_code,operation,handler_key,payload_version,permission_key,is_active)
VALUES
  ('business','vehicle_financials','activity_edit','edit','vehicles.financial.activity.edit',1,'expenses.edit',false),
  ('business','vehicle_financials','activity_void','delete','vehicles.financial.activity.void',1,'expenses.edit',false),
  ('business','vehicle_financials','loan_edit','edit','vehicles.financial.loan.edit',1,'expenses.edit',false),
  ('business','vehicle_financials','loan_void','delete','vehicles.financial.loan.void',1,'expenses.edit',false),
  ('business','vehicle_financials','emi_edit','edit','vehicles.financial.emi.edit',1,'expenses.edit',false),
  ('business','vehicle_financials','emi_void','delete','vehicles.financial.emi.void',1,'expenses.edit',false)
ON CONFLICT (scope_kind,domain_code,action_code) DO NOTHING;

CREATE OR REPLACE FUNCTION public.guard_vehicle_financial_record_update()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $function$
DECLARE
  kind text;
  capability record;
  capability_found boolean;
  req public.record_change_requests%ROWTYPE;
  decision_row public.record_change_decisions%ROWTYPE;
  old_json jsonb:=to_jsonb(OLD);
  new_json jsonb:=to_jsonb(NEW);
BEGIN
  kind:=CASE TG_TABLE_NAME WHEN 'vehicle_activity_logs' THEN 'activity'
    WHEN 'vehicle_loans' THEN 'loan' WHEN 'vehicle_loan_payments' THEN 'emi' ELSE NULL END;
  SELECT * INTO capability FROM record_change_private.vehicle_financial_execution_context c
  WHERE c.backend_pid=pg_backend_pid() AND c.transaction_id=txid_current()
    AND c.source_kind=kind AND c.source_id=OLD.id AND c.actor_id=auth.uid();
  capability_found:=FOUND;
  IF NOT capability_found AND kind='loan' THEN
    IF OLD.disbursement_voucher_id IS NULL
       AND NEW.disbursement_voucher_id IS NOT NULL
       AND OLD.disbursement_posted_at IS NULL
       AND NEW.disbursement_posted_at IS NOT NULL
       AND (new_json-'disbursement_voucher_id'-'disbursement_posted_at')
           IS NOT DISTINCT FROM (old_json-'disbursement_voucher_id'-'disbursement_posted_at')
       AND public.has_business_role(OLD.business_id,'accountant')
       AND EXISTS (
         SELECT 1 FROM public.vehicle_loan_accounting_links link
         WHERE link.business_id=OLD.business_id AND link.source_kind='disbursement'
           AND link.source_id=OLD.id AND link.voucher_id=NEW.disbursement_voucher_id
       )
       AND EXISTS (
         SELECT 1 FROM public.accounting_vouchers voucher
         WHERE voucher.business_id=OLD.business_id AND voucher.id=NEW.disbursement_voucher_id
       ) THEN
      -- The existing SECURITY DEFINER disbursement RPC may set only the two
      -- voucher-link fields after inserting its matching immutable link.
      RETURN NEW;
    END IF;
  END IF;
  IF NOT capability_found THEN RAISE EXCEPTION 'Vehicle financial records can only be changed through approved requests' USING ERRCODE='42501'; END IF;
  SELECT * INTO req FROM public.record_change_requests WHERE id=capability.request_id;
  SELECT * INTO decision_row FROM public.record_change_decisions
  WHERE request_id=capability.request_id AND decision='approved';
  IF NOT FOUND OR req.source_record_id<>OLD.id OR req.business_id<>OLD.business_id
     OR decision_row.actor_id<>auth.uid() OR req.source_version<>OLD.updated_at::text THEN
    RAISE EXCEPTION 'Matching approved request and current vehicle financial source version are required' USING ERRCODE='42501';
  END IF;
  IF NEW.id<>OLD.id OR NEW.business_id<>OLD.business_id
     OR NEW.created_by<>OLD.created_by OR NEW.created_at<>OLD.created_at THEN
    RAISE EXCEPTION 'Vehicle financial identity and creation history are immutable';
  END IF;
  IF capability.operation='approved_void' THEN
    IF kind='loan' THEN
      IF NEW.status<>'voided' OR NEW.voided_at IS NULL OR NEW.voided_by IS DISTINCT FROM auth.uid()
         OR (new_json-'status'-'voided_at'-'voided_by'-'updated_at')
            IS DISTINCT FROM (old_json-'status'-'voided_at'-'voided_by'-'updated_at') THEN
        RAISE EXCEPTION 'Loan void may only set its void status and audit fields';
      END IF;
    ELSE
      IF NEW.record_status<>'voided' OR NEW.voided_at IS NULL OR NEW.voided_by IS DISTINCT FROM auth.uid()
         OR (new_json-'record_status'-'voided_at'-'voided_by'-'updated_at')
            IS DISTINCT FROM (old_json-'record_status'-'voided_at'-'voided_by'-'updated_at') THEN
        RAISE EXCEPTION 'Record void may only set its void status and audit fields';
      END IF;
    END IF;
  ELSIF capability.operation='approved_edit' THEN
    IF kind='loan' THEN
      IF NEW.status IS DISTINCT FROM OLD.status OR NEW.voided_at IS DISTINCT FROM OLD.voided_at
         OR NEW.voided_by IS DISTINCT FROM OLD.voided_by THEN RAISE EXCEPTION 'Loan edit cannot change status'; END IF;
    ELSE
      IF NEW.record_status IS DISTINCT FROM OLD.record_status OR NEW.voided_at IS DISTINCT FROM OLD.voided_at
         OR NEW.voided_by IS DISTINCT FROM OLD.voided_by THEN RAISE EXCEPTION 'Record edit cannot change void status'; END IF;
    END IF;
  ELSE
    RAISE EXCEPTION 'Invalid vehicle financial change capability' USING ERRCODE='42501';
  END IF;
  RETURN NEW;
END;
$function$;
REVOKE ALL ON FUNCTION public.guard_vehicle_financial_record_update() FROM PUBLIC,anon,authenticated;

DROP TRIGGER IF EXISTS vehicle_activity_financial_approval_guard ON public.vehicle_activity_logs;
CREATE TRIGGER vehicle_activity_financial_approval_guard BEFORE UPDATE ON public.vehicle_activity_logs
FOR EACH ROW EXECUTE FUNCTION public.guard_vehicle_financial_record_update();
DROP TRIGGER IF EXISTS vehicle_loan_financial_approval_guard ON public.vehicle_loans;
CREATE TRIGGER vehicle_loan_financial_approval_guard BEFORE UPDATE ON public.vehicle_loans
FOR EACH ROW EXECUTE FUNCTION public.guard_vehicle_financial_record_update();
DROP TRIGGER IF EXISTS vehicle_emi_financial_approval_guard ON public.vehicle_loan_payments;
CREATE TRIGGER vehicle_emi_financial_approval_guard BEFORE UPDATE ON public.vehicle_loan_payments
FOR EACH ROW EXECUTE FUNCTION public.guard_vehicle_financial_record_update();

CREATE OR REPLACE FUNCTION public.can_read_record_change_request(_request_id uuid)
RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $function$
DECLARE req public.record_change_requests%ROWTYPE; action_row public.record_change_action_registry%ROWTYPE;
  party_kind text; actor_rank smallint;
BEGIN
  IF auth.uid() IS NULL THEN RETURN false; END IF;
  SELECT * INTO req FROM public.record_change_requests WHERE id=_request_id;
  IF NOT FOUND THEN RETURN false; END IF;
  IF req.scope_kind='business' THEN
    actor_rank:=COALESCE(public.business_role_rank(req.business_id,auth.uid()),0);
    IF actor_rank<=0 OR (req.requested_by<>auth.uid() AND actor_rank<50)
       OR (req.branch_id IS NOT NULL AND NOT public.can_access_branch(req.business_id,req.branch_id)) THEN RETURN false; END IF;
    SELECT * INTO action_row FROM public.record_change_action_registry WHERE id=req.action_id;
    IF NOT FOUND THEN RETURN false; END IF;
    IF action_row.domain_code='parties' THEN
      SELECT kind INTO party_kind FROM public.parties WHERE id=req.source_record_id AND business_id=req.business_id;
      IF NOT FOUND THEN RETURN false; END IF;
      IF party_kind='customer' THEN RETURN public.has_permission(req.business_id,'customers.view'); END IF;
      IF party_kind='supplier' THEN RETURN public.has_permission(req.business_id,'suppliers.view'); END IF;
      RETURN false;
    ELSIF action_row.domain_code='quotations' THEN
      RETURN public.has_permission(req.business_id,'sales.view') AND public.can_access_branch(req.business_id,req.branch_id);
    ELSIF action_row.domain_code='vehicles' THEN
      IF action_row.action_code IN ('vehicle_edit','vehicle_deactivate') THEN
        RETURN EXISTS (SELECT 1 FROM public.vehicle_records v WHERE v.id=req.source_record_id
          AND v.business_id=req.business_id AND v.branch_id=req.branch_id
          AND public.has_permission(req.business_id,'expenses.view') AND public.can_access_branch(req.business_id,v.branch_id));
      ELSIF action_row.action_code IN ('driver_edit','driver_deactivate') THEN
        RETURN req.branch_id IS NULL AND EXISTS (SELECT 1 FROM public.vehicle_drivers d
          WHERE d.id=req.source_record_id AND d.business_id=req.business_id)
          AND public.has_permission(req.business_id,'expenses.view');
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

CREATE OR REPLACE FUNCTION public.request_vehicle_financial_record_change(
  _business_id uuid,_record_kind text,_record_id uuid,_operation text,
  _proposed jsonb,_reason text,_idempotency_key text
) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $function$
DECLARE source_row record; action_row public.record_change_action_registry%ROWTYPE;
  existing_request public.record_change_requests%ROWTYPE; v_action_code text;
  source_snapshot jsonb; source_version text; source_branch uuid; is_posted boolean:=false;
  request_id uuid;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication is required' USING ERRCODE='42501'; END IF;
  IF _record_kind NOT IN ('activity','loan','emi') OR _operation NOT IN ('edit','delete') THEN
    RAISE EXCEPTION 'Vehicle activity, loan and EMI records support edit or approved void only';
  END IF;
  IF _reason IS NULL OR char_length(btrim(_reason)) NOT BETWEEN 3 AND 1000 THEN RAISE EXCEPTION 'A reason between 3 and 1000 characters is required'; END IF;
  IF _idempotency_key IS NULL OR char_length(_idempotency_key) NOT BETWEEN 8 AND 160 THEN RAISE EXCEPTION 'A valid idempotency key is required'; END IF;

  IF _record_kind='activity' THEN
    SELECT a.*,v.branch_id AS source_branch INTO source_row FROM public.vehicle_activity_logs a
      JOIN public.vehicle_records v ON v.business_id=a.business_id AND v.id=a.vehicle_id
      WHERE a.id=_record_id AND a.business_id=_business_id FOR UPDATE OF a;
    IF NOT FOUND THEN RAISE EXCEPTION 'Vehicle activity not found'; END IF;
    source_branch:=source_row.source_branch; source_snapshot:=to_jsonb(source_row); source_version:=source_row.updated_at::text;
    is_posted:=EXISTS(SELECT 1 FROM public.vehicle_accounting_links WHERE business_id=_business_id AND activity_id=_record_id);
    v_action_code:=CASE _operation WHEN 'edit' THEN 'activity_edit' ELSE 'activity_void' END;
    IF source_row.record_status<>'active' THEN RAISE EXCEPTION 'Voided activity cannot be changed'; END IF;
    IF _operation='edit' AND (_proposed IS NULL OR jsonb_typeof(_proposed)<>'object' OR _proposed='{}'::jsonb
      OR EXISTS(SELECT 1 FROM jsonb_object_keys(_proposed) k WHERE k NOT IN
        ('driver_id','activity_type','activity_date','quantity','unit_rate','amount','location','description'))) THEN
      RAISE EXCEPTION 'Activity edit contains unsupported or empty fields';
    END IF;
    IF _operation='delete' AND _proposed IS NOT NULL THEN RAISE EXCEPTION 'Void request cannot contain an edit payload'; END IF;
    IF _operation='edit' AND _proposed ? 'activity_type' AND (_proposed->>'activity_type') NOT IN ('trip','income','fuel','charging','service','repair','other') THEN RAISE EXCEPTION 'Invalid activity type'; END IF;
    IF _operation='edit' AND _proposed ? 'amount' AND (jsonb_typeof(_proposed->'amount')<>'number' OR (_proposed->>'amount')::numeric<0 OR scale((_proposed->>'amount')::numeric)>2) THEN RAISE EXCEPTION 'Invalid activity amount'; END IF;
  ELSIF _record_kind='loan' THEN
    SELECT l.*,v.branch_id AS source_branch INTO source_row FROM public.vehicle_loans l
      JOIN public.vehicle_records v ON v.business_id=l.business_id AND v.id=l.vehicle_id
      WHERE l.id=_record_id AND l.business_id=_business_id FOR UPDATE OF l;
    IF NOT FOUND THEN RAISE EXCEPTION 'Vehicle loan not found'; END IF;
    source_branch:=source_row.source_branch; source_snapshot:=to_jsonb(source_row); source_version:=source_row.updated_at::text;
    is_posted:=EXISTS(SELECT 1 FROM public.vehicle_loan_accounting_links WHERE business_id=_business_id AND source_kind='disbursement' AND source_id=_record_id);
    v_action_code:=CASE _operation WHEN 'edit' THEN 'loan_edit' ELSE 'loan_void' END;
    IF source_row.status='voided' THEN RAISE EXCEPTION 'Voided loan cannot be changed'; END IF;
    IF _operation='edit' AND (_proposed IS NULL OR jsonb_typeof(_proposed)<>'object' OR _proposed='{}'::jsonb
      OR EXISTS(SELECT 1 FROM jsonb_object_keys(_proposed) k WHERE k NOT IN
        ('lender','loan_reference','principal','annual_interest_rate','start_date','emi_amount','next_due_date','disbursement_method','disbursement_account_id','notes'))) THEN
      RAISE EXCEPTION 'Loan edit contains unsupported or empty fields';
    END IF;
    IF _operation='delete' AND _proposed IS NOT NULL THEN RAISE EXCEPTION 'Void request cannot contain an edit payload'; END IF;
  ELSE
    SELECT p.*,v.branch_id AS source_branch INTO source_row FROM public.vehicle_loan_payments p
      JOIN public.vehicle_loans l ON l.business_id=p.business_id AND l.id=p.loan_id
      JOIN public.vehicle_records v ON v.business_id=l.business_id AND v.id=l.vehicle_id
      WHERE p.id=_record_id AND p.business_id=_business_id FOR UPDATE OF p;
    IF NOT FOUND THEN RAISE EXCEPTION 'Vehicle EMI payment not found'; END IF;
    source_branch:=source_row.source_branch; source_snapshot:=to_jsonb(source_row); source_version:=source_row.updated_at::text;
    is_posted:=EXISTS(SELECT 1 FROM public.vehicle_loan_accounting_links WHERE business_id=_business_id AND source_kind='emi' AND source_id=_record_id);
    v_action_code:=CASE _operation WHEN 'edit' THEN 'emi_edit' ELSE 'emi_void' END;
    IF source_row.record_status<>'active' THEN RAISE EXCEPTION 'Voided EMI payment cannot be changed'; END IF;
    IF _operation='edit' AND (_proposed IS NULL OR jsonb_typeof(_proposed)<>'object' OR _proposed='{}'::jsonb
      OR EXISTS(SELECT 1 FROM jsonb_object_keys(_proposed) k WHERE k NOT IN
        ('payment_date','amount','principal_component','interest_component','reference','notes'))) THEN
      RAISE EXCEPTION 'EMI edit contains unsupported or empty fields';
    END IF;
    IF _operation='delete' AND _proposed IS NOT NULL THEN RAISE EXCEPTION 'Void request cannot contain an edit payload'; END IF;
  END IF;

  IF is_posted THEN
    RAISE EXCEPTION 'This record is already posted to accounting. Use the voucher reversal/replacement workflow; direct source changes are blocked.';
  END IF;
  IF _record_kind='loan' AND EXISTS(SELECT 1 FROM public.vehicle_loan_payments WHERE business_id=_business_id AND loan_id=_record_id AND record_status='active') THEN
    RAISE EXCEPTION 'Loan details cannot be changed while active EMI records exist. Correct or void EMI records first.';
  END IF;
  IF NOT public.has_permission(_business_id,'expenses.view') OR NOT public.can_access_branch(_business_id,source_branch) THEN
    RAISE EXCEPTION 'Vehicle financial record view permission or branch access denied' USING ERRCODE='42501';
  END IF;
  SELECT * INTO action_row FROM public.record_change_action_registry a
    WHERE a.scope_kind='business' AND a.domain_code='vehicle_financials'
      AND a.action_code=v_action_code AND a.operation=_operation AND a.is_active;
  IF NOT FOUND THEN RAISE EXCEPTION 'Vehicle financial approval action is not active'; END IF;

  SELECT * INTO existing_request FROM public.record_change_requests
    WHERE scope_kind='business' AND business_id=_business_id AND requested_by=auth.uid() AND idempotency_key=_idempotency_key;
  IF FOUND THEN
    IF existing_request.source_record_id<>_record_id OR existing_request.operation<>_operation
       OR existing_request.action_id<>action_row.id OR existing_request.proposed_snapshot IS DISTINCT FROM _proposed THEN
      RAISE EXCEPTION 'Idempotency key was already used for another vehicle financial change';
    END IF;
    RETURN existing_request.id;
  END IF;
  INSERT INTO public.record_change_requests(scope_kind,business_id,branch_id,action_id,source_record_id,source_version,
    operation,reason,source_snapshot,proposed_snapshot,requested_by,idempotency_key)
  VALUES('business',_business_id,source_branch,action_row.id,_record_id,source_version,_operation,btrim(_reason),
    source_snapshot,_proposed,auth.uid(),_idempotency_key)
  RETURNING id INTO request_id;
  RETURN request_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.execute_vehicle_financial_record_change(_request_id uuid,_idempotency_key text)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $function$
DECLARE req public.record_change_requests%ROWTYPE; action_row public.record_change_action_registry%ROWTYPE;
  decision_row public.record_change_decisions%ROWTYPE; source_row record; prior_execution public.record_change_executions%ROWTYPE;
  kind text; next_version text; execution_id uuid; handler text;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication is required' USING ERRCODE='42501'; END IF;
  IF _idempotency_key IS NULL OR char_length(_idempotency_key) NOT BETWEEN 8 AND 160 THEN RAISE EXCEPTION 'A valid execution idempotency key is required'; END IF;
  SELECT * INTO req FROM public.record_change_requests WHERE id=_request_id FOR UPDATE;
  IF NOT FOUND OR req.scope_kind<>'business' OR req.operation NOT IN ('edit','delete') THEN RAISE EXCEPTION 'Vehicle financial change request not found'; END IF;
  SELECT * INTO prior_execution FROM public.record_change_executions WHERE request_id=_request_id AND idempotency_key=_idempotency_key;
  IF FOUND THEN RETURN prior_execution.id; END IF;
  SELECT * INTO decision_row FROM public.record_change_decisions WHERE request_id=_request_id AND decision='approved';
  IF NOT FOUND OR decision_row.actor_id<>auth.uid() THEN RAISE EXCEPTION 'The approving authority must execute this change' USING ERRCODE='42501'; END IF;
  SELECT * INTO action_row FROM public.record_change_action_registry WHERE id=req.action_id;
  IF NOT FOUND OR NOT action_row.is_active OR action_row.domain_code<>'vehicle_financials'
     OR action_row.operation<>req.operation OR action_row.permission_key<>'expenses.edit' THEN
    RAISE EXCEPTION 'Vehicle financial approval handler is not active or its mapping changed' USING ERRCODE='42501';
  END IF;
  IF COALESCE(public.business_role_rank(req.business_id,auth.uid()),0)<80
     OR NOT public.has_permission(req.business_id,'expenses.edit')
     OR NOT public.can_access_branch(req.business_id,req.branch_id) THEN
    RAISE EXCEPTION 'Current authority lacks vehicle financial edit permission or branch access' USING ERRCODE='42501';
  END IF;
  kind:=CASE action_row.action_code WHEN 'activity_edit' THEN 'activity' WHEN 'activity_void' THEN 'activity'
    WHEN 'loan_edit' THEN 'loan' WHEN 'loan_void' THEN 'loan' WHEN 'emi_edit' THEN 'emi' WHEN 'emi_void' THEN 'emi' ELSE NULL END;
  handler:=action_row.handler_key;
  IF kind IS NULL THEN RAISE EXCEPTION 'Unknown vehicle financial change handler'; END IF;
  IF kind='activity' THEN
    SELECT a.* INTO source_row FROM public.vehicle_activity_logs a WHERE a.id=req.source_record_id AND a.business_id=req.business_id FOR UPDATE;
  ELSIF kind='loan' THEN
    SELECT l.* INTO source_row FROM public.vehicle_loans l WHERE l.id=req.source_record_id AND l.business_id=req.business_id FOR UPDATE;
  ELSE
    SELECT p.* INTO source_row FROM public.vehicle_loan_payments p WHERE p.id=req.source_record_id AND p.business_id=req.business_id FOR UPDATE;
  END IF;
  IF NOT FOUND THEN RAISE EXCEPTION 'Vehicle financial source no longer exists'; END IF;
  IF source_row.updated_at::text<>req.source_version THEN
    INSERT INTO public.record_change_executions(request_id,decision_id,handler_key,outcome,source_version_before,
      failure_code,failure_detail,idempotency_key,executed_by)
    VALUES(req.id,decision_row.id,handler,'stale',source_row.updated_at::text,'stale_source',
      'The source record changed after this request. Submit a new request.',_idempotency_key,auth.uid())
    RETURNING id INTO execution_id;
    RETURN execution_id;
  END IF;
  IF (kind='activity' AND EXISTS(SELECT 1 FROM public.vehicle_accounting_links WHERE business_id=req.business_id AND activity_id=req.source_record_id))
     OR (kind='loan' AND EXISTS(SELECT 1 FROM public.vehicle_loan_accounting_links WHERE business_id=req.business_id AND source_kind='disbursement' AND source_id=req.source_record_id))
     OR (kind='emi' AND EXISTS(SELECT 1 FROM public.vehicle_loan_accounting_links WHERE business_id=req.business_id AND source_kind='emi' AND source_id=req.source_record_id)) THEN
    RAISE EXCEPTION 'Voucher-linked records require reversal/replacement workflow; no source change was applied.';
  END IF;
  IF kind='loan' AND EXISTS(SELECT 1 FROM public.vehicle_loan_payments WHERE business_id=req.business_id AND loan_id=req.source_record_id AND record_status='active') THEN
    RAISE EXCEPTION 'Loan details cannot be changed while active EMI records exist';
  END IF;
  INSERT INTO record_change_private.vehicle_financial_execution_context(backend_pid,transaction_id,source_kind,source_id,request_id,operation,actor_id)
  VALUES(pg_backend_pid(),txid_current(),kind,source_row.id,req.id,CASE req.operation WHEN 'edit' THEN 'approved_edit' ELSE 'approved_void' END,auth.uid());

  IF kind='activity' THEN
    IF req.operation='edit' THEN
      UPDATE public.vehicle_activity_logs SET
        driver_id=CASE WHEN req.proposed_snapshot ? 'driver_id' THEN (req.proposed_snapshot->>'driver_id')::uuid ELSE driver_id END,
        activity_type=CASE WHEN req.proposed_snapshot ? 'activity_type' THEN req.proposed_snapshot->>'activity_type' ELSE activity_type END,
        activity_date=CASE WHEN req.proposed_snapshot ? 'activity_date' THEN (req.proposed_snapshot->>'activity_date')::date ELSE activity_date END,
        quantity=CASE WHEN req.proposed_snapshot ? 'quantity' THEN (req.proposed_snapshot->>'quantity')::numeric ELSE quantity END,
        unit_rate=CASE WHEN req.proposed_snapshot ? 'unit_rate' THEN (req.proposed_snapshot->>'unit_rate')::numeric ELSE unit_rate END,
        amount=CASE WHEN req.proposed_snapshot ? 'amount' THEN (req.proposed_snapshot->>'amount')::numeric ELSE amount END,
        location=CASE WHEN req.proposed_snapshot ? 'location' THEN req.proposed_snapshot->>'location' ELSE location END,
        description=CASE WHEN req.proposed_snapshot ? 'description' THEN req.proposed_snapshot->>'description' ELSE description END,
        updated_at=clock_timestamp() WHERE id=source_row.id AND business_id=req.business_id RETURNING updated_at::text INTO next_version;
    ELSE
      UPDATE public.vehicle_activity_logs SET record_status='voided',voided_at=clock_timestamp(),voided_by=auth.uid(),updated_at=clock_timestamp()
      WHERE id=source_row.id AND business_id=req.business_id RETURNING updated_at::text INTO next_version;
    END IF;
  ELSIF kind='loan' THEN
    IF req.operation='edit' THEN
      UPDATE public.vehicle_loans SET
        lender=CASE WHEN req.proposed_snapshot ? 'lender' THEN btrim(req.proposed_snapshot->>'lender') ELSE lender END,
        loan_reference=CASE WHEN req.proposed_snapshot ? 'loan_reference' THEN req.proposed_snapshot->>'loan_reference' ELSE loan_reference END,
        principal=CASE WHEN req.proposed_snapshot ? 'principal' THEN (req.proposed_snapshot->>'principal')::numeric ELSE principal END,
        annual_interest_rate=CASE WHEN req.proposed_snapshot ? 'annual_interest_rate' THEN (req.proposed_snapshot->>'annual_interest_rate')::numeric ELSE annual_interest_rate END,
        start_date=CASE WHEN req.proposed_snapshot ? 'start_date' THEN (req.proposed_snapshot->>'start_date')::date ELSE start_date END,
        emi_amount=CASE WHEN req.proposed_snapshot ? 'emi_amount' THEN (req.proposed_snapshot->>'emi_amount')::numeric ELSE emi_amount END,
        next_due_date=CASE WHEN req.proposed_snapshot ? 'next_due_date' THEN (req.proposed_snapshot->>'next_due_date')::date ELSE next_due_date END,
        disbursement_method=CASE WHEN req.proposed_snapshot ? 'disbursement_method' THEN req.proposed_snapshot->>'disbursement_method' ELSE disbursement_method END,
        disbursement_account_id=CASE WHEN req.proposed_snapshot ? 'disbursement_account_id' THEN (req.proposed_snapshot->>'disbursement_account_id')::uuid ELSE disbursement_account_id END,
        notes=CASE WHEN req.proposed_snapshot ? 'notes' THEN req.proposed_snapshot->>'notes' ELSE notes END,
        updated_at=clock_timestamp() WHERE id=source_row.id AND business_id=req.business_id RETURNING updated_at::text INTO next_version;
    ELSE
      UPDATE public.vehicle_loans SET status='voided',voided_at=clock_timestamp(),voided_by=auth.uid(),updated_at=clock_timestamp()
      WHERE id=source_row.id AND business_id=req.business_id AND status<>'voided' RETURNING updated_at::text INTO next_version;
    END IF;
  ELSE
    IF req.operation='edit' THEN
      UPDATE public.vehicle_loan_payments SET
        payment_date=CASE WHEN req.proposed_snapshot ? 'payment_date' THEN (req.proposed_snapshot->>'payment_date')::date ELSE payment_date END,
        amount=CASE WHEN req.proposed_snapshot ? 'amount' THEN (req.proposed_snapshot->>'amount')::numeric ELSE amount END,
        principal_component=CASE WHEN req.proposed_snapshot ? 'principal_component' THEN (req.proposed_snapshot->>'principal_component')::numeric ELSE principal_component END,
        interest_component=CASE WHEN req.proposed_snapshot ? 'interest_component' THEN (req.proposed_snapshot->>'interest_component')::numeric ELSE interest_component END,
        reference=CASE WHEN req.proposed_snapshot ? 'reference' THEN req.proposed_snapshot->>'reference' ELSE reference END,
        notes=CASE WHEN req.proposed_snapshot ? 'notes' THEN req.proposed_snapshot->>'notes' ELSE notes END,
        updated_at=clock_timestamp() WHERE id=source_row.id AND business_id=req.business_id RETURNING updated_at::text INTO next_version;
    ELSE
      UPDATE public.vehicle_loan_payments SET record_status='voided',voided_at=clock_timestamp(),voided_by=auth.uid(),updated_at=clock_timestamp()
      WHERE id=source_row.id AND business_id=req.business_id RETURNING updated_at::text INTO next_version;
    END IF;
  END IF;
  IF next_version IS NULL THEN RAISE EXCEPTION 'Vehicle financial change could not be applied'; END IF;
  DELETE FROM record_change_private.vehicle_financial_execution_context
  WHERE backend_pid=pg_backend_pid() AND transaction_id=txid_current() AND source_kind=kind
    AND source_id=source_row.id AND request_id=req.id AND actor_id=auth.uid();
  INSERT INTO public.record_change_executions(request_id,decision_id,handler_key,outcome,source_version_before,
    source_version_after,result_record_id,idempotency_key,executed_by)
  VALUES(req.id,decision_row.id,handler,'executed',source_row.updated_at::text,next_version,
    source_row.id,_idempotency_key,auth.uid()) RETURNING id INTO execution_id;
  RETURN execution_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.list_vehicle_financial_record_change_requests(_business_id uuid)
RETURNS TABLE(request_id uuid,source_record_id uuid,action_code text,operation text,reason text,
  source_snapshot jsonb,proposed_snapshot jsonb,requested_by uuid,requested_at timestamptz,
  decision text,decision_reason text,decided_by uuid,decided_at timestamptz,
  execution_id uuid,execution_outcome text,executed_at timestamptz)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $function$
DECLARE actor_rank smallint;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication is required' USING ERRCODE='42501'; END IF;
  actor_rank:=COALESCE(public.business_role_rank(_business_id,auth.uid()),0);
  IF actor_rank<=0 OR NOT public.has_permission(_business_id,'expenses.view') THEN
    RAISE EXCEPTION 'Vehicle expense view permission is required' USING ERRCODE='42501';
  END IF;
  RETURN QUERY SELECT r.id,r.source_record_id,a.action_code,r.operation,r.reason,r.source_snapshot,r.proposed_snapshot,
    r.requested_by,r.created_at,COALESCE(d.decision,'pending'::text),d.decision_reason,d.actor_id,d.created_at,e.id,e.outcome,e.created_at
  FROM public.record_change_requests r JOIN public.record_change_action_registry a ON a.id=r.action_id
  LEFT JOIN LATERAL(SELECT x.decision,x.decision_reason,x.actor_id,x.created_at FROM public.record_change_decisions x
    WHERE x.request_id=r.id ORDER BY x.created_at DESC,x.id DESC LIMIT 1)d ON true
  LEFT JOIN LATERAL(SELECT x.id,x.outcome,x.created_at FROM public.record_change_executions x
    WHERE x.request_id=r.id ORDER BY x.created_at DESC,x.id DESC LIMIT 1)e ON true
  WHERE r.scope_kind='business' AND r.business_id=_business_id AND a.domain_code='vehicle_financials'
    AND (r.requested_by=auth.uid() OR actor_rank>=50)
    AND (r.branch_id IS NULL OR public.can_access_branch(r.business_id,r.branch_id))
  ORDER BY r.created_at DESC,r.id DESC LIMIT 200;
END;
$function$;

REVOKE ALL ON FUNCTION public.request_vehicle_financial_record_change(uuid,text,uuid,text,jsonb,text,text) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.execute_vehicle_financial_record_change(uuid,text) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.list_vehicle_financial_record_change_requests(uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.request_vehicle_financial_record_change(uuid,text,uuid,text,jsonb,text,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.execute_vehicle_financial_record_change(uuid,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.list_vehicle_financial_record_change_requests(uuid) TO authenticated;

-- Deliberately inactive until the isolated tests and matching UI are merged.
COMMIT;
