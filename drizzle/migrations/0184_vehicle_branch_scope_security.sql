-- 0184: enforce branch access at the database boundary for vehicle records.
-- Drivers remain business-scoped because a driver may serve multiple branches.
-- Vehicle activity, loans, payments and accounting-link visibility follow the vehicle branch.

-- SECURITY DEFINER helpers avoid making INSERT policies depend on SELECT policies
-- for the related vehicle/loan rows. They disclose only a branch-access boolean.
CREATE OR REPLACE FUNCTION public.can_access_vehicle(_business_id uuid,_vehicle_id uuid)
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=''
AS $
  SELECT auth.uid() IS NOT NULL AND EXISTS (
    SELECT 1 FROM public.vehicle_records vr
    WHERE vr.business_id=_business_id AND vr.id=_vehicle_id
      AND public.can_access_branch(vr.business_id,vr.branch_id)
  )
$;

CREATE OR REPLACE FUNCTION public.can_access_vehicle_loan(_business_id uuid,_loan_id uuid)
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=''
AS $
  SELECT auth.uid() IS NOT NULL AND EXISTS (
    SELECT 1 FROM public.vehicle_loans vl
    WHERE vl.business_id=_business_id AND vl.id=_loan_id
      AND public.can_access_vehicle(vl.business_id,vl.vehicle_id)
  )
$;

CREATE OR REPLACE FUNCTION public.can_access_vehicle_loan_payment(_business_id uuid,_payment_id uuid)
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=''
AS $
  SELECT auth.uid() IS NOT NULL AND EXISTS (
    SELECT 1 FROM public.vehicle_loan_payments vp
    WHERE vp.business_id=_business_id AND vp.id=_payment_id
      AND public.can_access_vehicle_loan(vp.business_id,vp.loan_id)
  )
$;

REVOKE ALL ON FUNCTION public.can_access_vehicle(uuid,uuid) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.can_access_vehicle_loan(uuid,uuid) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.can_access_vehicle_loan_payment(uuid,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.can_access_vehicle(uuid,uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.can_access_vehicle_loan(uuid,uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.can_access_vehicle_loan_payment(uuid,uuid) TO authenticated;


DROP POLICY IF EXISTS vehicle_records_read ON public.vehicle_records;
CREATE POLICY vehicle_records_read ON public.vehicle_records
  FOR SELECT TO authenticated
  USING (
    public.has_permission(business_id,'expenses.view')
    AND public.can_access_branch(business_id,branch_id)
  );

DROP POLICY IF EXISTS vehicle_records_insert ON public.vehicle_records;
CREATE POLICY vehicle_records_insert ON public.vehicle_records
  FOR INSERT TO authenticated
  WITH CHECK (
    public.has_permission(business_id,'expenses.create')
    AND created_by=auth.uid()
    AND public.can_access_branch(business_id,branch_id)
  );

DROP POLICY IF EXISTS vehicle_activity_logs_read ON public.vehicle_activity_logs;
CREATE POLICY vehicle_activity_logs_read ON public.vehicle_activity_logs
  FOR SELECT TO authenticated
  USING (
    public.has_permission(business_id,'expenses.view')
    AND public.can_access_vehicle(business_id,vehicle_id)
  );

DROP POLICY IF EXISTS vehicle_activity_logs_insert ON public.vehicle_activity_logs;
CREATE POLICY vehicle_activity_logs_insert ON public.vehicle_activity_logs
  FOR INSERT TO authenticated
  WITH CHECK (
    public.has_permission(business_id,'expenses.create')
    AND created_by=auth.uid()
    AND EXISTS (
      SELECT 1 FROM public.vehicle_records vr
      WHERE vr.business_id=vehicle_activity_logs.business_id
        AND vr.id=vehicle_activity_logs.vehicle_id
        AND public.can_access_branch(vr.business_id,vr.branch_id)
    )
  );

DROP POLICY IF EXISTS vehicle_loans_read ON public.vehicle_loans;
CREATE POLICY vehicle_loans_read ON public.vehicle_loans
  FOR SELECT TO authenticated
  USING (
    public.has_permission(business_id,'expenses.view')
    AND public.can_access_vehicle(business_id,vehicle_id)
  );

DROP POLICY IF EXISTS vehicle_loans_insert ON public.vehicle_loans;
CREATE POLICY vehicle_loans_insert ON public.vehicle_loans
  FOR INSERT TO authenticated
  WITH CHECK (
    public.has_permission(business_id,'expenses.create')
    AND created_by=auth.uid()
    AND EXISTS (
      SELECT 1 FROM public.vehicle_records vr
      WHERE vr.business_id=vehicle_loans.business_id
        AND vr.id=vehicle_loans.vehicle_id
        AND public.can_access_branch(vr.business_id,vr.branch_id)
    )
  );

DROP POLICY IF EXISTS vehicle_loan_payments_read ON public.vehicle_loan_payments;
CREATE POLICY vehicle_loan_payments_read ON public.vehicle_loan_payments
  FOR SELECT TO authenticated
  USING (
    public.has_permission(business_id,'expenses.view')
    AND public.can_access_vehicle_loan(business_id,loan_id)
  );

DROP POLICY IF EXISTS vehicle_loan_payments_insert ON public.vehicle_loan_payments;
CREATE POLICY vehicle_loan_payments_insert ON public.vehicle_loan_payments
  FOR INSERT TO authenticated
  WITH CHECK (
    public.has_permission(business_id,'expenses.create')
    AND created_by=auth.uid()
    AND EXISTS (
      SELECT 1
      FROM public.vehicle_loans vl
      JOIN public.vehicle_records vr
        ON vr.business_id=vl.business_id AND vr.id=vl.vehicle_id
      WHERE vl.business_id=vehicle_loan_payments.business_id
        AND vl.id=vehicle_loan_payments.loan_id
        AND public.can_access_branch(vr.business_id,vr.branch_id)
    )
  );

DROP POLICY IF EXISTS vehicle_accounting_links_read ON public.vehicle_accounting_links;
CREATE POLICY vehicle_accounting_links_read ON public.vehicle_accounting_links
  FOR SELECT TO authenticated
  USING (
    public.has_permission(business_id,'expenses.view')
    AND EXISTS (
      SELECT 1 FROM public.vehicle_activity_logs va
      WHERE va.business_id=vehicle_accounting_links.business_id
        AND va.id=vehicle_accounting_links.activity_id
        AND public.can_access_vehicle(va.business_id,va.vehicle_id)
    )
  );

DROP POLICY IF EXISTS vehicle_loan_accounting_links_read ON public.vehicle_loan_accounting_links;
CREATE POLICY vehicle_loan_accounting_links_read ON public.vehicle_loan_accounting_links
  FOR SELECT TO authenticated
  USING (
    public.has_permission(business_id,'expenses.view')
    AND (
      (
        source_kind='disbursement'
        AND public.can_access_vehicle_loan(business_id,source_id)
      )
      OR
      (
        source_kind='emi'
        AND public.can_access_vehicle_loan_payment(business_id,source_id)
      )
    )
  );
