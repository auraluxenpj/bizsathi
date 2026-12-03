-- 0142: add immutable audit-log coverage to HR records and lifecycle tables.
-- This migration does not change HR authorization, lifecycle rules, or payroll immutability.
-- The existing audit_row() function records actor, business, operation, and OLD/NEW snapshots.
-- Keep append-only ledgers and payroll guards intact; this adds evidence, not new mutation rights.

DO $$
DECLARE
  v_table text;
  v_tables text[] := ARRAY[
    'hr_attendance',
    'hr_attendance_policies',
    'hr_employee_records',
    'hr_leave_balance_entries',
    'hr_leave_balance_overrides',
    'hr_leave_requests',
    'hr_leave_types',
    'hr_payroll_items',
    'hr_payroll_runs',
    'hr_salary_structures',
    'hr_shift_assignments',
    'hr_shifts'
  ];
BEGIN
  FOREACH v_table IN ARRAY v_tables LOOP
    IF to_regclass(format('public.%I', v_table)) IS NULL THEN
      RAISE EXCEPTION 'Required HR table public.% is missing; refusing partial audit coverage', v_table;
    END IF;
    IF NOT EXISTS (
      SELECT 1 FROM information_schema.columns
      WHERE table_schema='public' AND table_name=v_table AND column_name='business_id'
    ) THEN
      RAISE EXCEPTION 'Required business_id is missing from public.%', v_table;
    END IF;
  END LOOP;
END $$;

DROP TRIGGER IF EXISTS hr_attendance_audit ON public.hr_attendance;
CREATE TRIGGER hr_attendance_audit AFTER INSERT OR UPDATE OR DELETE ON public.hr_attendance
FOR EACH ROW EXECUTE FUNCTION public.audit_row();

DROP TRIGGER IF EXISTS hr_attendance_policies_audit ON public.hr_attendance_policies;
CREATE TRIGGER hr_attendance_policies_audit AFTER INSERT OR UPDATE OR DELETE ON public.hr_attendance_policies
FOR EACH ROW EXECUTE FUNCTION public.audit_row();

DROP TRIGGER IF EXISTS hr_employee_records_audit ON public.hr_employee_records;
CREATE TRIGGER hr_employee_records_audit AFTER INSERT OR UPDATE OR DELETE ON public.hr_employee_records
FOR EACH ROW EXECUTE FUNCTION public.audit_row();

DROP TRIGGER IF EXISTS hr_leave_balance_entries_audit ON public.hr_leave_balance_entries;
CREATE TRIGGER hr_leave_balance_entries_audit AFTER INSERT OR UPDATE OR DELETE ON public.hr_leave_balance_entries
FOR EACH ROW EXECUTE FUNCTION public.audit_row();

DROP TRIGGER IF EXISTS hr_leave_balance_overrides_audit ON public.hr_leave_balance_overrides;
CREATE TRIGGER hr_leave_balance_overrides_audit AFTER INSERT OR UPDATE OR DELETE ON public.hr_leave_balance_overrides
FOR EACH ROW EXECUTE FUNCTION public.audit_row();

DROP TRIGGER IF EXISTS hr_leave_requests_audit ON public.hr_leave_requests;
CREATE TRIGGER hr_leave_requests_audit AFTER INSERT OR UPDATE OR DELETE ON public.hr_leave_requests
FOR EACH ROW EXECUTE FUNCTION public.audit_row();

DROP TRIGGER IF EXISTS hr_leave_types_audit ON public.hr_leave_types;
CREATE TRIGGER hr_leave_types_audit AFTER INSERT OR UPDATE OR DELETE ON public.hr_leave_types
FOR EACH ROW EXECUTE FUNCTION public.audit_row();

DROP TRIGGER IF EXISTS hr_payroll_items_audit ON public.hr_payroll_items;
CREATE TRIGGER hr_payroll_items_audit AFTER INSERT OR UPDATE OR DELETE ON public.hr_payroll_items
FOR EACH ROW EXECUTE FUNCTION public.audit_row();

DROP TRIGGER IF EXISTS hr_payroll_runs_audit ON public.hr_payroll_runs;
CREATE TRIGGER hr_payroll_runs_audit AFTER INSERT OR UPDATE OR DELETE ON public.hr_payroll_runs
FOR EACH ROW EXECUTE FUNCTION public.audit_row();

DROP TRIGGER IF EXISTS hr_salary_structures_audit ON public.hr_salary_structures;
CREATE TRIGGER hr_salary_structures_audit AFTER INSERT OR UPDATE OR DELETE ON public.hr_salary_structures
FOR EACH ROW EXECUTE FUNCTION public.audit_row();

DROP TRIGGER IF EXISTS hr_shift_assignments_audit ON public.hr_shift_assignments;
CREATE TRIGGER hr_shift_assignments_audit AFTER INSERT OR UPDATE OR DELETE ON public.hr_shift_assignments
FOR EACH ROW EXECUTE FUNCTION public.audit_row();

DROP TRIGGER IF EXISTS hr_shifts_audit ON public.hr_shifts;
CREATE TRIGGER hr_shifts_audit AFTER INSERT OR UPDATE OR DELETE ON public.hr_shifts
FOR EACH ROW EXECUTE FUNCTION public.audit_row();
