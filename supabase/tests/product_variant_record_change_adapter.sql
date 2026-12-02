-- Typed product-variant approval adapter remains inactive until UI and final-write guards ship.
DO $test$
DECLARE
  request_fn text;
  execute_fn text;
  action_count integer;
  action_active boolean;
BEGIN
  SELECT pg_get_functiondef('public.request_product_variant_change(uuid,uuid,jsonb,text,text)'::regprocedure)
    INTO request_fn;
  SELECT pg_get_functiondef('public.execute_product_variant_change(uuid,text)'::regprocedure)
    INTO execute_fn;
  SELECT count(*),coalesce(bool_or(is_active),false)
    INTO action_count,action_active
    FROM public.record_change_action_registry
   WHERE scope_kind='business' AND domain_code='inventory' AND action_code='variant_edit';

  IF action_count<>1 OR action_active THEN
    RAISE EXCEPTION 'Variant edit approval action must exist exactly once and remain inactive';
  END IF;
  IF position('inventory.variant.edit' IN execute_fn)=0
     OR position('stale_source' IN execute_fn)=0
     OR position('record_change_executions' IN execute_fn)=0 THEN
    RAISE EXCEPTION 'Variant execution must be typed, version-checked and evidenced';
  END IF;
  IF position('purchase_price' IN request_fn)=0
     OR position('other.purchase_price' IN request_fn)=0
     OR position('other.purchase_price' IN execute_fn)=0
     OR position('round' IN request_fn)=0
     OR position('1000' IN request_fn)=0 THEN
    RAISE EXCEPTION 'Purchase-price permission must be checked at request and execution';
  END IF;
  IF position('catalogue_sizes' IN request_fn)>0
     OR position('catalogue_sizes' IN execute_fn)>0
     OR position('sku=' IN execute_fn)>0
     OR position('is_active=' IN execute_fn)>0
     OR position('image_path=' IN execute_fn)>0
     OR position('auraluxe_variant_id=' IN execute_fn)>0 THEN
    RAISE EXCEPTION 'Variant adapter must not mutate SKU identity, sizes, active state, media or Auraluxe mapping';
  END IF;
  IF has_function_privilege('anon','public.request_product_variant_change(uuid,uuid,jsonb,text,text)','EXECUTE')
     OR NOT has_function_privilege('authenticated','public.request_product_variant_change(uuid,uuid,jsonb,text,text)','EXECUTE')
     OR has_function_privilege('anon','public.execute_product_variant_change(uuid,text)','EXECUTE')
     OR NOT has_function_privilege('authenticated','public.execute_product_variant_change(uuid,text)','EXECUTE') THEN
    RAISE EXCEPTION 'Typed adapter RPC grants are incorrect';
  END IF;
  IF (SELECT prosecdef FROM pg_proc WHERE oid='public.request_product_variant_change(uuid,uuid,jsonb,text,text)'::regprocedure) IS DISTINCT FROM true
     OR (SELECT prosecdef FROM pg_proc WHERE oid='public.execute_product_variant_change(uuid,text)'::regprocedure) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'Typed adapter RPCs must be SECURITY DEFINER';
  END IF;
END
$test$;
