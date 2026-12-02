-- Verify that operational catalogue sync and publication-only sync remain isolated.
-- This is a definition/privilege test and does not require live catalogue rows.
DO $test$
DECLARE
  catalogue_helper text;
  product_handler text;
  variant_handler text;
  standard_claim text;
  publication_claim text;
  product_trigger text;
  variant_trigger text;
BEGIN
  SELECT pg_get_functiondef('public.enqueue_auraluxe_catalogue_variant(uuid)'::regprocedure)
    INTO catalogue_helper;
  SELECT pg_get_functiondef('public.enqueue_auraluxe_catalogue_from_product()'::regprocedure)
    INTO product_handler;
  SELECT pg_get_functiondef('public.enqueue_auraluxe_catalogue_from_variant()'::regprocedure)
    INTO variant_handler;
  SELECT pg_get_functiondef('public.claim_auraluxe_catalogue_outbox(uuid,uuid,integer)'::regprocedure)
    INTO standard_claim;
  SELECT pg_get_functiondef('public.claim_auraluxe_publication_outbox(uuid,uuid,integer)'::regprocedure)
    INTO publication_claim;
  SELECT pg_get_triggerdef(oid) INTO product_trigger
    FROM pg_trigger WHERE tgname='auraluxe_catalogue_product_outbox' AND NOT tgisinternal;
  SELECT pg_get_triggerdef(oid) INTO variant_trigger
    FROM pg_trigger WHERE tgname='auraluxe_catalogue_variant_outbox' AND NOT tgisinternal;

  IF position('published' IN catalogue_helper)>0 THEN
    RAISE EXCEPTION 'Ordinary catalogue payload must not contain publication state';
  END IF;
  IF position('v_catalogue_changed' IN product_handler)=0
     OR position('v_publication_changed' IN product_handler)=0
     OR position('publication_only' IN product_handler)=0 THEN
    RAISE EXCEPTION 'Product updates must separate catalogue and publication changes';
  END IF;
  IF position('NEW.is_active IS DISTINCT FROM OLD.is_active' IN variant_handler)=0
     OR position('publication_only' IN variant_handler)=0
     OR position('active_variant.is_active' IN variant_handler)=0 THEN
    RAISE EXCEPTION 'Variant activation changes must use the product-level publication-only queue';
  END IF;
  IF position('active_variant.is_active' IN product_handler)=0 THEN
    RAISE EXCEPTION 'Product publication must reflect whether any variant remains active';
  END IF;
  IF product_trigger IS NULL OR position('website_published' IN product_trigger)=0
     OR position('is_active' IN product_trigger)=0 THEN
    RAISE EXCEPTION 'Product publication/activation changes must reach the dedicated event handler';
  END IF;
  IF variant_trigger IS NULL OR position('is_active' IN variant_trigger)=0 THEN
    RAISE EXCEPTION 'Variant activation changes must reach the dedicated event handler';
  END IF;
  IF position('publication_only' IN standard_claim)=0
     OR position('IS DISTINCT FROM ''true''' IN standard_claim)=0 THEN
    RAISE EXCEPTION 'Operational catalogue publisher must exclude publication-only events';
  END IF;
  IF position('publication_only' IN publication_claim)=0
     OR position('payload->>''publication_only''=''true''' IN publication_claim)=0 THEN
    RAISE EXCEPTION 'Publication publisher must claim only publication-only events';
  END IF;
  IF has_function_privilege('authenticated','public.enqueue_auraluxe_catalogue_variant(uuid)','EXECUTE')
     OR has_function_privilege('authenticated','public.enqueue_auraluxe_catalogue_from_product()','EXECUTE')
     OR has_function_privilege('authenticated','public.enqueue_auraluxe_catalogue_from_variant()','EXECUTE') THEN
    RAISE EXCEPTION 'Internal catalogue outbox trigger functions must not be executable by authenticated clients';
  END IF;
END
$test$;
