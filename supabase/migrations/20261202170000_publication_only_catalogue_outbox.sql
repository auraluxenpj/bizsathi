-- Keep catalogue master-data events separate from publication-only events.
-- Pure publication and active-state changes must never enqueue a full catalogue payload.
CREATE OR REPLACE FUNCTION public.enqueue_auraluxe_catalogue_variant(_variant_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v public.product_variants%rowtype;
  p public.products%rowtype;
BEGIN
  IF current_setting('app.catalogue_sync_origin',true)='auraluxe' THEN RETURN; END IF;
  SELECT * INTO v FROM public.product_variants WHERE id=_variant_id;
  IF NOT FOUND THEN RETURN; END IF;
  SELECT * INTO p FROM public.products WHERE id=v.product_id AND business_id=v.business_id;
  IF NOT FOUND OR v.business_id<>'c0f0ed15-97e4-4859-ac8f-a2d4e81f5b01'::uuid THEN RETURN; END IF;

  INSERT INTO public.auraluxe_catalogue_outbox(business_id,sku,payload)
  VALUES(v.business_id,v.sku,jsonb_build_object(
    'product_id',p.id,'variant_id',v.id,'name',p.name,'category',p.category,
    'variant_name',v.name,'model_code',v.model_code,'sku',v.sku,'unit',v.unit,
    'purchase_price',v.purchase_price,'mrp',v.mrp,'selling_price',v.selling_price,
    'wholesale_price',v.wholesale_price,'reorder_level',v.reorder_level,
    'notes',coalesce(v.catalogue_notes,p.catalogue_notes),'barcode',v.barcode
  ));
END;
$$;

CREATE OR REPLACE FUNCTION public.enqueue_auraluxe_catalogue_from_product()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v record;
  v_catalogue_changed boolean;
  v_publication_changed boolean;
BEGIN
  IF current_setting('app.catalogue_sync_origin',true)='auraluxe' THEN RETURN NEW; END IF;
  IF NEW.business_id<>'c0f0ed15-97e4-4859-ac8f-a2d4e81f5b01'::uuid THEN RETURN NEW; END IF;
  IF TG_OP<>'UPDATE' THEN RETURN NEW; END IF;

  v_catalogue_changed :=
    NEW.name IS DISTINCT FROM OLD.name
    OR NEW.category IS DISTINCT FROM OLD.category
    OR NEW.catalogue_sizes IS DISTINCT FROM OLD.catalogue_sizes
    OR NEW.catalogue_notes IS DISTINCT FROM OLD.catalogue_notes;

  v_publication_changed :=
    NEW.website_published IS DISTINCT FROM OLD.website_published
    OR NEW.is_active IS DISTINCT FROM OLD.is_active;

  IF v_catalogue_changed THEN
    FOR v IN
      SELECT id FROM public.product_variants
       WHERE business_id=NEW.business_id AND product_id=NEW.id
       ORDER BY id
    LOOP
      PERFORM public.enqueue_auraluxe_catalogue_variant(v.id);
    END LOOP;
  END IF;

  IF v_publication_changed AND NEW.auraluxe_product_id IS NOT NULL THEN
    FOR v IN
      SELECT id,sku,auraluxe_variant_id
        FROM public.product_variants
       WHERE business_id=NEW.business_id AND product_id=NEW.id
         AND auraluxe_variant_id IS NOT NULL
         AND nullif(btrim(sku),'') IS NOT NULL
       ORDER BY id
    LOOP
      INSERT INTO public.auraluxe_catalogue_outbox(business_id,sku,payload)
      VALUES(NEW.business_id,v.sku,jsonb_build_object(
        'publication_only',true,
        'bizsathi_product_id',NEW.id,
        'bizsathi_variant_id',v.id,
        'auraluxe_product_id',NEW.auraluxe_product_id,
        'auraluxe_variant_id',v.auraluxe_variant_id,
        'sku',v.sku,
        'published',(NEW.website_published AND NEW.is_active AND EXISTS (
          SELECT 1 FROM public.product_variants active_variant
           WHERE active_variant.business_id=NEW.business_id
             AND active_variant.product_id=NEW.id AND active_variant.is_active
        ))
      ));
    END LOOP;
  END IF;
  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.enqueue_auraluxe_catalogue_from_variant()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  p public.products%rowtype;
BEGIN
  IF current_setting('app.catalogue_sync_origin',true)='auraluxe' THEN RETURN NEW; END IF;
  IF NEW.business_id<>'c0f0ed15-97e4-4859-ac8f-a2d4e81f5b01'::uuid THEN RETURN NEW; END IF;

  IF TG_OP='INSERT' THEN
    PERFORM public.enqueue_auraluxe_catalogue_variant(NEW.id);
  ELSIF NEW.name IS DISTINCT FROM OLD.name
     OR NEW.sku IS DISTINCT FROM OLD.sku
     OR NEW.barcode IS DISTINCT FROM OLD.barcode
     OR NEW.unit IS DISTINCT FROM OLD.unit
     OR NEW.selling_price IS DISTINCT FROM OLD.selling_price
     OR NEW.purchase_price IS DISTINCT FROM OLD.purchase_price
     OR NEW.mrp IS DISTINCT FROM OLD.mrp
     OR NEW.wholesale_price IS DISTINCT FROM OLD.wholesale_price
     OR NEW.reorder_level IS DISTINCT FROM OLD.reorder_level
     OR NEW.model_code IS DISTINCT FROM OLD.model_code
     OR NEW.catalogue_notes IS DISTINCT FROM OLD.catalogue_notes THEN
    PERFORM public.enqueue_auraluxe_catalogue_variant(NEW.id);
  END IF;

  IF TG_OP='UPDATE' AND NEW.is_active IS DISTINCT FROM OLD.is_active THEN
    SELECT * INTO p FROM public.products
     WHERE id=NEW.product_id AND business_id=NEW.business_id;
    IF FOUND AND p.auraluxe_product_id IS NOT NULL
       AND NEW.auraluxe_variant_id IS NOT NULL
       AND nullif(btrim(NEW.sku),'') IS NOT NULL THEN
      INSERT INTO public.auraluxe_catalogue_outbox(business_id,sku,payload)
      VALUES(NEW.business_id,NEW.sku,jsonb_build_object(
        'publication_only',true,
        'bizsathi_product_id',p.id,
        'bizsathi_variant_id',NEW.id,
        'auraluxe_product_id',p.auraluxe_product_id,
        'auraluxe_variant_id',NEW.auraluxe_variant_id,
        'sku',NEW.sku,
        'published',(p.website_published AND p.is_active AND EXISTS (
          SELECT 1 FROM public.product_variants active_variant
           WHERE active_variant.business_id=NEW.business_id
             AND active_variant.product_id=NEW.product_id AND active_variant.is_active
        ))
      ));
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.enqueue_auraluxe_catalogue_variant(uuid) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.enqueue_auraluxe_catalogue_from_product() FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.enqueue_auraluxe_catalogue_from_variant() FROM PUBLIC,anon,authenticated;
