-- 0138: AURALUXE is the sole authority for product size lists.
-- BizSathi -> AURALUXE catalogue events must never carry size values.
CREATE OR REPLACE FUNCTION public.enqueue_auraluxe_catalogue_variant(_variant_id uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE v public.product_variants%rowtype; p public.products%rowtype;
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
    'published',(p.website_published AND p.is_active AND v.is_active),
    'notes',coalesce(v.catalogue_notes,p.catalogue_notes),
    'barcode',v.barcode
  ));
END $$;

REVOKE ALL ON FUNCTION public.enqueue_auraluxe_catalogue_variant(uuid) FROM PUBLIC,anon,authenticated;
