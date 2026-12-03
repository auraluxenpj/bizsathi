-- 0167: remove the obsolete one-argument payroll-paid RPC overload.
-- The only supported endpoint is the permission-checked (run_id, paid_date) signature from 0166.
DROP FUNCTION IF EXISTS public.hr_mark_payroll_paid(uuid);
