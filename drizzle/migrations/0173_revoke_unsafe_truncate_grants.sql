-- 0173: RLS does not protect TRUNCATE. Remove direct table-level truncate
-- privileges from client roles on HR and rental operational tables.
REVOKE TRUNCATE ON TABLE
  public.hr_attendance,
  public.hr_attendance_policies,
  public.hr_employee_records,
  public.hr_leave_balance_entries,
  public.hr_leave_requests,
  public.hr_leave_types,
  public.hr_payroll_items,
  public.hr_payroll_runs,
  public.hr_salary_structures,
  public.hr_shift_assignments,
  public.hr_shifts,
  public.rental_loan_payments,
  public.rental_loans,
  public.rental_other_income
FROM anon, authenticated;
