-- 0172: align party INSERT RLS with the existing permission trigger and server function.
DROP POLICY IF EXISTS parties_add ON public.parties;
CREATE POLICY parties_add ON public.parties FOR INSERT TO authenticated
  WITH CHECK (
    (kind='customer' AND public.has_permission(business_id,'customers.create'))
    OR (kind='supplier' AND public.has_permission(business_id,'suppliers.create'))
  );
