-- BizSathi is the only catalogue authority for the Auraluxe storefront.
-- Inactive BizSathi products/variants must be sent as unpublished.
DO $test$
DECLARE
  enqueue_body text;
  snapshot_body text;
  product_trigger text;
  variant_trigger text;
  product_enqueue_body text;
  variant_enqueue_body text;
  size_guard_body text;
  size_sync_body text;
  size_guard_trigger text;
BEGIN
  SELECT pg_get_functiondef('public.enqueue_auraluxe_catalogue_variant(uuid)'::regprocedure)
    INTO enqueue_body;
  SELECT pg_get_functiondef('public.get_auraluxe_catalogue_snapshot(uuid)'::regprocedure)
    INTO snapshot_body;
  SELECT pg_get_triggerdef(oid) INTO product_trigger
    FROM pg_trigger WHERE tgname='auraluxe_catalogue_product_outbox' AND NOT tgisinternal;
  SELECT pg_get_triggerdef(oid) INTO variant_trigger
    FROM pg_trigger WHERE tgname='auraluxe_catalogue_variant_outbox' AND NOT tgisinternal;
  SELECT pg_get_functiondef('public.enqueue_auraluxe_catalogue_from_product()'::regprocedure)
    INTO product_enqueue_body;
  SELECT pg_get_functiondef('public.enqueue_auraluxe_catalogue_from_variant()'::regprocedure)
    INTO variant_enqueue_body;
  SELECT pg_get_functiondef('public.guard_auraluxe_size_authority()'::regprocedure)
    INTO size_guard_body;
  SELECT pg_get_functiondef('public.apply_auraluxe_product_sizes(uuid,jsonb)'::regprocedure)
    INTO size_sync_body;
  SELECT pg_get_triggerdef(oid) INTO size_guard_trigger
    FROM pg_trigger WHERE tgname='guard_auraluxe_size_authority' AND NOT tgisinternal;

  IF position('publication_only' IN product_enqueue_body)=0
     OR position('p.website_published AND p.is_active AND v.is_active' IN product_enqueue_body)=0
     OR position('publication_only' IN variant_enqueue_body)=0
     OR position('p.website_published AND p.is_active AND NEW.is_active' IN variant_enqueue_body)=0 THEN
    RAISE EXCEPTION 'Publication-only events must compute effective publication from product and variant active state';
  END IF;
  IF position('published' IN enqueue_body)>0 THEN
    RAISE EXCEPTION 'Incremental catalogue payloads must not carry publication state';
  END IF;
  IF position('p.website_published AND p.is_active AND v.is_active' IN snapshot_body)=0 THEN
    RAISE EXCEPTION 'Full BizSathi snapshot must publish only active products and variants';
  END IF;
  IF product_trigger IS NULL OR position('is_active' IN product_trigger)=0 THEN
    RAISE EXCEPTION 'Product activation changes must enqueue catalogue events';
  END IF;
  IF variant_trigger IS NULL OR position('is_active' IN variant_trigger)=0 THEN
    RAISE EXCEPTION 'Variant activation changes must enqueue catalogue events';
  END IF;
  IF size_guard_trigger IS NULL OR position('catalogue_sizes' IN size_guard_body)=0
     OR position('app.catalogue_sync_origin' IN size_guard_body)=0 THEN
    RAISE EXCEPTION 'AURALUXE size authority must be enforced by a product-row trigger';
  END IF;
  IF position('WITH ORDINALITY' IN size_sync_body)=0
     OR NOT has_function_privilege('service_role','public.apply_auraluxe_product_sizes(uuid,jsonb)','EXECUTE')
     OR has_function_privilege('authenticated','public.apply_auraluxe_product_sizes(uuid,jsonb)','EXECUTE') THEN
    RAISE EXCEPTION 'Only the service role may apply ordered Auraluxe size snapshots';
  END IF;
  IF position('''sizes''' IN enqueue_body)>0 THEN
    RAISE EXCEPTION 'Outbound incremental catalogue events must not contain Auraluxe-owned sizes';
  END IF;
  IF NOT coalesce((SELECT catalogue_enabled FROM public.auraluxe_sync_control
    WHERE business_id='c0f0ed15-97e4-4859-ac8f-a2d4e81f5b01'::uuid),false) THEN
    RAISE EXCEPTION 'Owner-approved catalogue sync must remain enabled';
  END IF;
  IF coalesce((SELECT stock_enabled FROM public.auraluxe_sync_control
    WHERE business_id='c0f0ed15-97e4-4859-ac8f-a2d4e81f5b01'::uuid),true) THEN
    RAISE EXCEPTION 'Stock sync must remain disabled until baseline approval';
  END IF;
END
$test$;
