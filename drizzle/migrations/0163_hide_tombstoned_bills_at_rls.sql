-- 0163: enforce Bill Gallery tombstone hiding at the row-security boundary.
DROP POLICY IF EXISTS bills_read ON public.business_bills;
CREATE POLICY bills_read ON public.business_bills
  FOR SELECT TO authenticated
  USING (public.is_business_member(business_id) AND deleted_at IS NULL);
