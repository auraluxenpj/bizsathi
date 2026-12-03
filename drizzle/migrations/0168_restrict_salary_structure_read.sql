-- 0168: keep salary-structure detail limited to payroll managers.
-- General payroll.view is sufficient for payroll runs/items, not the salary master.
DROP POLICY IF EXISTS hr_salary_read ON public.hr_salary_structures;
CREATE POLICY hr_salary_read ON public.hr_salary_structures FOR SELECT TO authenticated
  USING (public.hr_can_manage_payroll(business_id));
