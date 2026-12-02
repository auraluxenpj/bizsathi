-- 0164: evaluate bill tombstones in a definer-scoped storage policy helper.
CREATE OR REPLACE FUNCTION public.bill_storage_object_visible(_path text)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $fn$
  SELECT public.is_business_member(public.bill_object_business(_path))
    AND NOT EXISTS (
      SELECT 1 FROM public.business_bills b
      WHERE b.storage_path=_path AND b.deleted_at IS NOT NULL
    )
$fn$;

REVOKE ALL ON FUNCTION public.bill_storage_object_visible(text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bill_storage_object_visible(text) TO authenticated;

DROP POLICY IF EXISTS bills_objects_read ON storage.objects;
CREATE POLICY bills_objects_read ON storage.objects
  FOR SELECT TO authenticated
  USING (bucket_id='bills' AND public.bill_storage_object_visible(name));
REVOKE ALL ON FUNCTION public.bill_storage_object_visible(text) FROM PUBLIC,anon;
