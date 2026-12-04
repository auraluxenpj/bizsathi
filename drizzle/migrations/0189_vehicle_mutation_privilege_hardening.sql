-- 0189: explicitly remove client UPDATE/DELETE on vehicle source records.
-- RLS alone is not a substitute for least-privilege table grants.
BEGIN;

REVOKE UPDATE, DELETE ON TABLE
  public.vehicle_records,
  public.vehicle_drivers,
  public.vehicle_activity_logs,
  public.vehicle_loans,
  public.vehicle_loan_payments
FROM PUBLIC, anon, authenticated;

-- Accounting links are written only by the controlled SECURITY DEFINER posting RPCs.
REVOKE INSERT, UPDATE, DELETE ON TABLE
  public.vehicle_accounting_links,
  public.vehicle_loan_accounting_links
FROM PUBLIC, anon, authenticated;

COMMIT;
