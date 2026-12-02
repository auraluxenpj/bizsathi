-- The variant approval inbox is business-scoped and redacts purchase cost without permission.
DO $test$
DECLARE
  reader_fn text;
BEGIN
  SELECT pg_get_functiondef('public.list_product_variant_record_change_requests(uuid)'::regprocedure)
    INTO reader_fn;
  IF position('inventory.view' IN reader_fn)=0
     OR position('business_role_rank' IN reader_fn)=0
     OR position('actor_rank>=50' IN reader_fn)=0
     OR position('purchase_price' IN reader_fn)=0
     OR position('source_snapshot-' IN reader_fn)=0
     OR position('proposed_snapshot-' IN reader_fn)=0
     OR position('domain_code=''inventory''' IN reader_fn)=0
     OR position('action_code=''variant_edit''' IN reader_fn)=0 THEN
    RAISE EXCEPTION 'Variant approval reader must enforce source scope and redact purchase cost';
  END IF;
  IF has_function_privilege('anon','public.list_product_variant_record_change_requests(uuid)','EXECUTE')
     OR NOT has_function_privilege('authenticated','public.list_product_variant_record_change_requests(uuid)','EXECUTE') THEN
    RAISE EXCEPTION 'Variant approval reader grants are incorrect';
  END IF;
  IF (SELECT prosecdef FROM pg_proc WHERE oid='public.list_product_variant_record_change_requests(uuid)'::regprocedure) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'Variant approval reader must be SECURITY DEFINER';
  END IF;
END
$test$;
