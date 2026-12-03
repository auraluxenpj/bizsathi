-- 0169: align catalogue and party UPDATE RLS with their existing permission triggers.
-- Creation remains under existing privileged/RPC gates. No delete policy is added:
-- products, variants and parties are referenced by inventory and transaction history.

DROP POLICY IF EXISTS parties_edit ON public.parties;
CREATE POLICY parties_edit ON public.parties FOR UPDATE TO authenticated
  USING (
    (kind='customer' AND public.has_permission(business_id,'customers.edit'))
    OR (kind='supplier' AND public.has_permission(business_id,'suppliers.edit'))
  )
  WITH CHECK (
    (kind='customer' AND public.has_permission(business_id,'customers.edit'))
    OR (kind='supplier' AND public.has_permission(business_id,'suppliers.edit'))
  );

DROP POLICY IF EXISTS products_edit ON public.products;
CREATE POLICY products_edit ON public.products FOR UPDATE TO authenticated
  USING (public.has_permission(business_id,'inventory.edit'))
  WITH CHECK (public.has_permission(business_id,'inventory.edit'));

DROP POLICY IF EXISTS variants_edit ON public.product_variants;
CREATE POLICY variants_edit ON public.product_variants FOR UPDATE TO authenticated
  USING (public.has_permission(business_id,'inventory.edit'))
  WITH CHECK (public.has_permission(business_id,'inventory.edit'));
