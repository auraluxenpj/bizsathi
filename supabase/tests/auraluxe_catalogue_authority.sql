-- BizSathi is the only operational catalogue authority for the Auraluxe storefront.
-- Product publication is mirrored through dedicated publication-only events, never
-- as a side effect of ordinary catalogue edits. Full cutover snapshots are explicit.
DO $test$
DECLARE
  enqueue_body text;
  snapshot_body text;
  product_trigger text;
  variant_trigger text;
  product_trigger_body text;
  variant_trigger_body text;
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
  SELECT pg_get_functiondef(tgfoid) INTO product_trigger_body
    FROM pg_trigger WHERE tgname='auraluxe_catalogue_product_outbox' AND NOT tgisinternal;
  SELECT pg_get_functiondef(tgfoid) INTO variant_trigger_body
    FROM pg_trigger WHERE tgname='auraluxe_catalogue_variant_outbox' AND NOT tgisinternal;
  SELECT pg_get_functiondef('public.guard_auraluxe_size_authority()'::regprocedure)
    INTO size_guard_body;
  SELECT pg_get_functiondef('public.apply_auraluxe_product_sizes(uuid,jsonb)'::regprocedure)
    INTO size_sync_body;
  SELECT pg_get_triggerdef(oid) INTO size_guard_trigger
    FROM pg_trigger WHERE tgname='guard_auraluxe_size_authority' AND NOT tgisinternal;

  IF enqueue_body IS NULL OR position('publication_only' IN enqueue_body)>0
     OR position('published' IN enqueue_body)>0 THEN
    RAISE EXCEPTION 'Incremental catalogue payloads must not carry publication state';
  END IF;
  IF position('is_active' IN product_trigger)=0
     OR position('publication_only' IN product_trigger_body)=0 THEN
    RAISE EXCEPTION 'Product publication and activation changes must use the publication-only trigger path';
  END IF;
  IF position('is_active' IN variant_trigger)=0
     OR position('publication_only' IN variant_trigger_body)=0 THEN
    RAISE EXCEPTION 'Variant activation changes must use the publication-only trigger path';
  END IF;
  IF position('p.website_published AND p.is_active AND v.is_active' IN snapshot_body)=0 THEN
    RAISE EXCEPTION 'The explicit full snapshot must derive publication from product and variant active state';
  END IF;
  IF position('sizes' IN enqueue_body)>0 THEN
    RAISE EXCEPTION 'Outbound incremental catalogue events must not contain Auraluxe-owned sizes';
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
