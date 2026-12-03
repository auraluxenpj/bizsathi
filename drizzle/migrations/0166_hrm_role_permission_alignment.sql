-- 0166: align HR data access with the business-scoped multi-role permission resolver.
-- Preserve the separate delegate exception for genuine over-balance leave approvals.
-- No employee, leave, attendance, salary, or payroll rows are rewritten.

CREATE OR REPLACE FUNCTION public.hr_can_manage_payroll(_business_id uuid)
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=public
AS $$ SELECT public.has_permission(_business_id,'hr.payroll.manage') $$;
REVOKE ALL ON FUNCTION public.hr_can_manage_payroll(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.hr_can_manage_payroll(uuid) TO authenticated;

-- Employee records: create/edit/view are independently assigned role permissions.
DROP POLICY IF EXISTS hr_employee_read ON public.hr_employee_records;
CREATE POLICY hr_employee_read ON public.hr_employee_records FOR SELECT TO authenticated
  USING (public.has_permission(business_id,'hr.employees.view') OR user_id=auth.uid());
DROP POLICY IF EXISTS hr_employee_insert ON public.hr_employee_records;
CREATE POLICY hr_employee_insert ON public.hr_employee_records FOR INSERT TO authenticated
  WITH CHECK (public.has_permission(business_id,'hr.employees.create') AND created_by=auth.uid() AND public.is_business_member(business_id));
DROP POLICY IF EXISTS hr_employee_update ON public.hr_employee_records;
CREATE POLICY hr_employee_update ON public.hr_employee_records FOR UPDATE TO authenticated
  USING (public.has_permission(business_id,'hr.employees.edit'))
  WITH CHECK (public.has_permission(business_id,'hr.employees.edit'));
-- Employee rows are retained for payroll and employment history. Use the exit lifecycle, not DELETE.

-- Attendance: split create/edit authority and permit audited correction of an erroneous record.
DROP POLICY IF EXISTS hr_attendance_read ON public.hr_attendance;
CREATE POLICY hr_attendance_read ON public.hr_attendance FOR SELECT TO authenticated
  USING (public.has_permission(business_id,'hr.attendance.view')
    OR public.has_permission(business_id,'hr.employees.view') OR user_id=auth.uid());
DROP POLICY IF EXISTS hr_attendance_insert ON public.hr_attendance;
CREATE POLICY hr_attendance_insert ON public.hr_attendance FOR INSERT TO authenticated
  WITH CHECK (public.has_permission(business_id,'hr.attendance.create') AND recorded_by=auth.uid() AND public.is_business_member(business_id));
DROP POLICY IF EXISTS hr_attendance_update ON public.hr_attendance;
CREATE POLICY hr_attendance_update ON public.hr_attendance FOR UPDATE TO authenticated
  USING (public.has_permission(business_id,'hr.attendance.edit'))
  WITH CHECK (public.has_permission(business_id,'hr.attendance.edit'));
GRANT DELETE ON public.hr_attendance TO authenticated;
DROP POLICY IF EXISTS hr_attendance_delete ON public.hr_attendance;
CREATE POLICY hr_attendance_delete ON public.hr_attendance FOR DELETE TO authenticated
  USING (public.has_permission(business_id,'hr.attendance.edit'));

-- Attendance policy configuration.
DROP POLICY IF EXISTS hr_attendance_policy_manage ON public.hr_attendance_policies;
CREATE POLICY hr_attendance_policy_manage ON public.hr_attendance_policies FOR ALL TO authenticated
  USING (public.has_permission(business_id,'hr.attendance.edit'))
  WITH CHECK (public.has_permission(business_id,'hr.attendance.edit') AND (updated_by IS NULL OR updated_by=auth.uid()));

-- Leave request review authority remains distinct from employee self-service and delegate override.
DROP POLICY IF EXISTS hr_leave_read ON public.hr_leave_requests;
CREATE POLICY hr_leave_read ON public.hr_leave_requests FOR SELECT TO authenticated
  USING (public.has_permission(business_id,'hr.leave.view') OR user_id=auth.uid());
DROP POLICY IF EXISTS hr_leave_update_manager ON public.hr_leave_requests;
CREATE POLICY hr_leave_update_manager ON public.hr_leave_requests FOR UPDATE TO authenticated
  USING (public.has_permission(business_id,'hr.leave.approve'))
  WITH CHECK (public.has_permission(business_id,'hr.leave.approve'));

DROP POLICY IF EXISTS hr_leave_types_manage ON public.hr_leave_types;
CREATE POLICY hr_leave_types_manage ON public.hr_leave_types FOR ALL TO authenticated
  USING (public.has_permission(business_id,'hr.leave.approve'))
  WITH CHECK (public.has_permission(business_id,'hr.leave.approve'));

-- Payroll visibility, generation, and approval are separate permissions.
DROP POLICY IF EXISTS hr_payroll_items_read ON public.hr_payroll_items;
CREATE POLICY hr_payroll_items_read ON public.hr_payroll_items FOR SELECT TO authenticated
  USING (public.has_permission(business_id,'hr.payroll.view') OR public.hr_can_read_own_payslip(business_id,payroll_run_id));
DROP POLICY IF EXISTS hr_payroll_runs_read ON public.hr_payroll_runs;
CREATE POLICY hr_payroll_runs_read ON public.hr_payroll_runs FOR SELECT TO authenticated
  USING (public.has_permission(business_id,'hr.payroll.view') OR public.hr_can_manage_payroll(business_id));

DROP POLICY IF EXISTS hr_salary_insert ON public.hr_salary_structures;
CREATE POLICY hr_salary_insert ON public.hr_salary_structures FOR INSERT TO authenticated
  WITH CHECK (public.hr_can_manage_payroll(business_id) AND created_by=auth.uid());
DROP POLICY IF EXISTS hr_salary_read ON public.hr_salary_structures;
CREATE POLICY hr_salary_read ON public.hr_salary_structures FOR SELECT TO authenticated
  USING (public.has_permission(business_id,'hr.payroll.view') OR public.hr_can_manage_payroll(business_id));
DROP POLICY IF EXISTS hr_salary_update ON public.hr_salary_structures;
CREATE POLICY hr_salary_update ON public.hr_salary_structures FOR UPDATE TO authenticated
  USING (public.hr_can_manage_payroll(business_id))
  WITH CHECK (public.hr_can_manage_payroll(business_id));
-- Salary structures are effective-dated history; no DELETE policy is added.

-- Shift configuration and assignments use the dedicated manage/view permissions.
DROP POLICY IF EXISTS hr_shift_assignments_read ON public.hr_shift_assignments;
CREATE POLICY hr_shift_assignments_read ON public.hr_shift_assignments FOR SELECT TO authenticated
  USING (public.has_permission(business_id,'hr.shifts.view') OR user_id=auth.uid());
DROP POLICY IF EXISTS hr_shift_assignments_insert ON public.hr_shift_assignments;
CREATE POLICY hr_shift_assignments_insert ON public.hr_shift_assignments FOR INSERT TO authenticated
  WITH CHECK (public.has_permission(business_id,'hr.shifts.manage') AND assigned_by=auth.uid());
DROP POLICY IF EXISTS hr_shift_assignments_update ON public.hr_shift_assignments;
CREATE POLICY hr_shift_assignments_update ON public.hr_shift_assignments FOR UPDATE TO authenticated
  USING (public.has_permission(business_id,'hr.shifts.manage'))
  WITH CHECK (public.has_permission(business_id,'hr.shifts.manage'));
DROP POLICY IF EXISTS hr_shift_assignments_delete ON public.hr_shift_assignments;
CREATE POLICY hr_shift_assignments_delete ON public.hr_shift_assignments FOR DELETE TO authenticated
  USING (public.has_permission(business_id,'hr.shifts.manage'));

DROP POLICY IF EXISTS hr_shifts_manage ON public.hr_shifts;
CREATE POLICY hr_shifts_manage ON public.hr_shifts FOR ALL TO authenticated
  USING (public.has_permission(business_id,'hr.shifts.manage'))
  WITH CHECK (public.has_permission(business_id,'hr.shifts.manage'));

-- Leave-review RPC: use assigned leave.approve authority while retaining the
-- explicit delegated-branch-manager exception for over-balance approvals.
CREATE OR REPLACE FUNCTION public.hr_review_leave_request(
  _business_id uuid,_request_id uuid,_decision text,_review_note text DEFAULT NULL,_override_reason text DEFAULT NULL
) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=public
AS $$
DECLARE v_id uuid; v_employee_user_id uuid;
BEGIN
  IF auth.uid() IS NULL OR NOT (
    public.has_permission(_business_id,'hr.leave.approve')
    OR (_decision='approved' AND NULLIF(btrim(_override_reason),'') IS NOT NULL AND EXISTS (
      SELECT 1 FROM public.hr_leave_requests lr
      WHERE lr.business_id=_business_id AND lr.id=_request_id
        AND lr.request_status='pending' AND public.hr_is_leave_delegate(_business_id,lr.user_id)
    ))
  ) THEN
    RAISE EXCEPTION 'Only a member with leave approval authority or the delegated branch manager may review this leave request' USING ERRCODE='42501';
  END IF;
  IF _decision NOT IN ('approved','rejected') OR char_length(COALESCE(_review_note,''))>500
     OR char_length(COALESCE(_override_reason,''))>500 THEN
    RAISE EXCEPTION 'Invalid leave review details';
  END IF;
  IF _override_reason IS NOT NULL AND char_length(btrim(_override_reason))=0 THEN
    RAISE EXCEPTION 'Override reason cannot be blank';
  END IF;
  IF _decision='approved' AND _override_reason IS NOT NULL THEN
    SELECT user_id INTO v_employee_user_id FROM public.hr_leave_requests
    WHERE business_id=_business_id AND id=_request_id AND request_status='pending';
    IF v_employee_user_id IS NULL OR NOT public.hr_is_leave_delegate(_business_id,v_employee_user_id) THEN
      RAISE EXCEPTION 'Only the delegated branch manager may submit a leave balance override' USING ERRCODE='42501';
    END IF;
  END IF;
  PERFORM set_config('app.hrm_leave_override_reason',
    CASE WHEN _decision='approved' THEN NULLIF(btrim(_override_reason),'') ELSE NULL END,true);
  UPDATE public.hr_leave_requests
  SET request_status=_decision,reviewed_by=auth.uid(),reviewed_at=now(),
      review_note=NULLIF(btrim(_review_note),''),updated_at=now()
  WHERE business_id=_business_id AND id=_request_id AND request_status='pending'
  RETURNING id INTO v_id;
  IF v_id IS NULL THEN RAISE EXCEPTION 'This request could not be reviewed. It may already have been processed.'; END IF;
  RETURN v_id;
END;
$$;
REVOKE ALL ON FUNCTION public.hr_review_leave_request(uuid,uuid,text,text,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.hr_review_leave_request(uuid,uuid,text,text,text) TO authenticated;

-- Leave-balance trigger: a manager is now defined by the assigned leave.approve
-- permission; delegates remain restricted to real shortfalls and a reason.
CREATE OR REPLACE FUNCTION public.hr_enforce_leave_balance_on_approval()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=public
AS $$
DECLARE
  v_annual numeric(6,2); v_accrual text; v_year integer; v_last_year integer;
  v_total_days integer; v_overlap_days integer; v_allocated numeric(8,2):=0;
  v_available numeric(8,2); v_delta numeric(8,2); v_reason text;
  v_override_available numeric(8,2); v_override_needed boolean:=false;
  v_is_manager boolean; v_is_delegate boolean;
BEGIN
  IF NEW.request_status<>'approved' OR (TG_OP='UPDATE' AND OLD.request_status='approved') THEN RETURN NEW; END IF;
  v_is_manager:=public.has_permission(NEW.business_id,'hr.leave.approve');
  v_is_delegate:=public.hr_is_leave_delegate(NEW.business_id,NEW.user_id);
  IF auth.uid() IS NULL OR NOT (v_is_manager OR v_is_delegate) THEN
    RAISE EXCEPTION 'Leave approval permission or delegated branch authority is required' USING ERRCODE='42501';
  END IF;
  PERFORM 1 FROM public.hr_employee_records WHERE business_id=NEW.business_id AND user_id=NEW.user_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Employee record not found'; END IF;
  SELECT annual_quota,accrual_method INTO v_annual,v_accrual
  FROM public.hr_leave_types WHERE business_id=NEW.business_id AND id=NEW.leave_type_id AND is_active;
  IF NOT FOUND THEN RAISE EXCEPTION 'Active leave type not found'; END IF;
  v_total_days:=(NEW.end_date-NEW.start_date)+1;
  v_year:=extract(year FROM NEW.start_date)::integer;
  v_last_year:=extract(year FROM NEW.end_date)::integer;
  WHILE v_year<=v_last_year LOOP
    IF v_year<extract(year FROM current_date)::integer THEN v_available:=v_annual;
    ELSIF v_year>extract(year FROM current_date)::integer THEN v_available:=CASE WHEN v_accrual='front_loaded' THEN v_annual ELSE 0 END;
    ELSE v_available:=CASE WHEN v_accrual='monthly' THEN round(v_annual*extract(month FROM current_date)::numeric/12,2) ELSE v_annual END;
    END IF;
    SELECT v_available+COALESCE(sum(delta_days),0) INTO v_available
    FROM public.hr_leave_balance_entries
    WHERE business_id=NEW.business_id AND user_id=NEW.user_id AND leave_type_id=NEW.leave_type_id AND leave_year=v_year;
    v_overlap_days:=(LEAST(NEW.end_date,make_date(v_year,12,31))-GREATEST(NEW.start_date,make_date(v_year,1,1)))+1;
    IF v_year=v_last_year THEN v_delta:=round(NEW.days-v_allocated,2);
    ELSE v_delta:=round(NEW.days*v_overlap_days/v_total_days,2); v_allocated:=v_allocated+v_delta; END IF;
    IF v_available+0.0001<v_delta THEN
      v_reason:=NULLIF(btrim(current_setting('app.hrm_leave_override_reason',true)),'');
      IF v_reason IS NULL OR char_length(v_reason)>500 THEN
        RAISE EXCEPTION 'Insufficient leave balance for %: requested % day(s), available % day(s). A delegated administrator override with a reason is required.',
          v_year,v_delta,round(v_available,2) USING ERRCODE='P0001';
      END IF;
      IF NOT v_is_delegate THEN
        RAISE EXCEPTION 'Only the delegated branch manager may approve a leave balance override' USING ERRCODE='42501';
      END IF;
      v_override_needed:=true;
      v_override_available:=LEAST(COALESCE(v_override_available,round(v_available,2)),round(v_available,2));
    END IF;
    v_year:=v_year+1;
  END LOOP;
  IF v_is_delegate AND NOT v_is_manager AND NOT v_override_needed THEN
    RAISE EXCEPTION 'Delegated approval is limited to requests that exceed the available leave balance' USING ERRCODE='42501';
  END IF;
  IF v_override_needed THEN
    INSERT INTO public.hr_leave_balance_overrides(
      business_id,request_id,user_id,leave_type_id,requested_days,available_days,reason,approved_by
    ) VALUES (NEW.business_id,NEW.id,NEW.user_id,NEW.leave_type_id,NEW.days,v_override_available,v_reason,auth.uid());
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.hr_enforce_leave_balance_on_approval() FROM PUBLIC,anon,authenticated;

CREATE OR REPLACE FUNCTION public.hr_mark_payroll_paid(_run_id uuid,_paid_date date DEFAULT current_date)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=public
AS $$
DECLARE v_business uuid;
BEGIN
  SELECT business_id INTO v_business FROM public.hr_payroll_runs WHERE id=_run_id FOR UPDATE;
  IF v_business IS NULL OR NOT public.has_permission(v_business,'hr.payroll.approve') THEN
    RAISE EXCEPTION 'Payroll approval permission is required to mark payroll paid' USING ERRCODE='42501';
  END IF;
  IF _paid_date IS NULL OR _paid_date>current_date THEN RAISE EXCEPTION 'Payment date must be today or earlier'; END IF;
  UPDATE public.hr_payroll_runs SET run_status='paid',paid_by=auth.uid(),
    paid_at=((_paid_date::timestamp+time '12:00:00') AT TIME ZONE 'Asia/Kathmandu')
  WHERE id=_run_id AND run_status='approved';
  IF NOT FOUND THEN RAISE EXCEPTION 'Only approved payroll can be marked paid'; END IF;
END;
$$;
REVOKE ALL ON FUNCTION public.hr_mark_payroll_paid(uuid,date) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.hr_mark_payroll_paid(uuid,date) TO authenticated;

COMMENT ON FUNCTION public.hr_can_manage_payroll(uuid) IS 'Checks the assigned business-scoped hr.payroll.manage permission.';
COMMENT ON FUNCTION public.hr_mark_payroll_paid(uuid,date) IS 'Requires assigned hr.payroll.approve authority; paid date is recorded in Nepal local time.';
