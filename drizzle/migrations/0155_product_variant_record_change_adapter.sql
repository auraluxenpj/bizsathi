-- 0155: first typed product-variant master-data approval adapter.
-- Deliberately inactive until the central approval UI and direct-write guards are complete.
INSERT INTO public.record_change_action_registry
  (scope_kind,domain_code,action_code,operation,handler_key,payload_version,permission_key,is_active)
VALUES
  ('business','inventory','variant_edit','edit','inventory.variant.edit',1,'inventory.edit',false)
ON CONFLICT (scope_kind,domain_code,action_code) DO NOTHING;

CREATE OR REPLACE FUNCTION public.request_product_variant_change(
  _business_id uuid,
  _variant_id uuid,
  _proposed jsonb,
  _reason text,
  _idempotency_key text
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $fn$
DECLARE
  variant_row public.product_variants%ROWTYPE;
  action_row public.record_change_action_registry%ROWTYPE;
  existing_request public.record_change_requests%ROWTYPE;
  source_snapshot jsonb;
  request_id uuid;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication is required' USING ERRCODE='42501';
  END IF;
  IF _reason IS NULL OR char_length(btrim(_reason)) NOT BETWEEN 3 AND 1000 THEN
    RAISE EXCEPTION 'A reason between 3 and 1000 characters is required';
  END IF;
  IF _idempotency_key IS NULL OR char_length(_idempotency_key) NOT BETWEEN 8 AND 160 THEN
    RAISE EXCEPTION 'A valid idempotency key is required';
  END IF;
  IF _proposed IS NULL OR jsonb_typeof(_proposed)<>'object' OR _proposed='{}'::jsonb
     OR EXISTS (
       SELECT 1 FROM jsonb_object_keys(_proposed) k
       WHERE k NOT IN ('name','barcode','unit','selling_price','purchase_price','mrp','wholesale_price','reorder_level','model_code','catalogue_notes')
     ) THEN
    RAISE EXCEPTION 'Variant edit contains unsupported or empty fields';
  END IF;

  IF EXISTS (
    SELECT 1 FROM jsonb_each(_proposed) e
    WHERE e.key IN ('name','barcode','unit','model_code','catalogue_notes')
      AND e.value <> 'null'::jsonb
      AND jsonb_typeof(e.value)<>'string'
  ) THEN RAISE EXCEPTION 'Variant text fields must be strings or null'; END IF;
  IF _proposed ? 'name' AND (jsonb_typeof(_proposed->'name')<>'string' OR char_length(btrim(_proposed->>'name')) NOT BETWEEN 1 AND 100) THEN
    RAISE EXCEPTION 'Variant name must contain 1 to 100 characters';
  END IF;
  IF _proposed ? 'barcode' AND _proposed->'barcode'<>'null'::jsonb AND char_length(_proposed->>'barcode')>100 THEN
    RAISE EXCEPTION 'Barcode is too long';
  END IF;
  IF _proposed ? 'unit' AND (jsonb_typeof(_proposed->'unit')<>'string' OR char_length(btrim(_proposed->>'unit')) NOT BETWEEN 1 AND 30) THEN
    RAISE EXCEPTION 'Unit must contain 1 to 30 characters';
  END IF;
  IF _proposed ? 'model_code' AND _proposed->'model_code'<>'null'::jsonb AND char_length(_proposed->>'model_code')>64 THEN
    RAISE EXCEPTION 'Model code is too long';
  END IF;
  IF _proposed ? 'catalogue_notes' AND _proposed->'catalogue_notes'<>'null'::jsonb AND char_length(_proposed->>'catalogue_notes')>2000 THEN
    RAISE EXCEPTION 'Catalogue notes are too long';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_each(_proposed) e
    WHERE e.key IN ('selling_price','purchase_price','mrp','wholesale_price','reorder_level')
      AND (
        jsonb_typeof(e.value)<>'number'
        OR (e.value #>> '{}')::numeric<0
        OR (e.value #>> '{}')::numeric>999999999
        OR (
          e.key='reorder_level'
          AND (e.value #>> '{}')::numeric*1000<>round((e.value #>> '{}')::numeric*1000)
        )
        OR (
          e.key<>'reorder_level'
          AND (e.value #>> '{}')::numeric*100<>round((e.value #>> '{}')::numeric*100)
        )
      )
  ) THEN RAISE EXCEPTION 'Prices must use at most two decimals and reorder level at most three decimals'; END IF;
  IF _proposed ? 'purchase_price' AND NOT public.has_permission(_business_id,'other.purchase_price') THEN
    RAISE EXCEPTION 'Purchase-price permission is required to request a cost change' USING ERRCODE='42501';
  END IF;

  SELECT * INTO variant_row
    FROM public.product_variants
   WHERE id=_variant_id AND business_id=_business_id
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Variant not found in this business'; END IF;

  SELECT * INTO action_row
    FROM public.record_change_action_registry
   WHERE scope_kind='business' AND domain_code='inventory'
     AND action_code='variant_edit' AND operation='edit' AND is_active;
  IF NOT FOUND THEN RAISE EXCEPTION 'Variant approval action is not active'; END IF;

  SELECT * INTO existing_request
    FROM public.record_change_requests
   WHERE scope_kind='business' AND business_id=_business_id
     AND requested_by=auth.uid() AND idempotency_key=_idempotency_key;
  IF FOUND THEN
    IF existing_request.source_record_id<>_variant_id
       OR existing_request.action_id<>action_row.id
       OR existing_request.proposed_snapshot IS DISTINCT FROM _proposed THEN
      RAISE EXCEPTION 'Idempotency key was already used for a different variant change';
    END IF;
    RETURN existing_request.id;
  END IF;

  source_snapshot := jsonb_build_object(
    'id',variant_row.id,'business_id',variant_row.business_id,
    'product_id',variant_row.product_id,'name',variant_row.name,
    'sku',variant_row.sku,'barcode',variant_row.barcode,'unit',variant_row.unit,
    'selling_price',variant_row.selling_price,'purchase_price',variant_row.purchase_price,
    'mrp',variant_row.mrp,'wholesale_price',variant_row.wholesale_price,
    'reorder_level',variant_row.reorder_level,'model_code',variant_row.model_code,
    'catalogue_notes',variant_row.catalogue_notes,'is_active',variant_row.is_active,
    'updated_at',variant_row.updated_at
  );

  INSERT INTO public.record_change_requests(
    scope_kind,business_id,action_id,source_record_id,source_version,
    operation,reason,source_snapshot,proposed_snapshot,requested_by,idempotency_key
  ) VALUES (
    'business',_business_id,action_row.id,_variant_id,variant_row.updated_at::text,
    'edit',btrim(_reason),source_snapshot,_proposed,auth.uid(),_idempotency_key
  ) RETURNING id INTO request_id;
  RETURN request_id;
END;
$fn$;

CREATE OR REPLACE FUNCTION public.execute_product_variant_change(
  _request_id uuid,
  _idempotency_key text
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $fn$
DECLARE
  req public.record_change_requests%ROWTYPE;
  action_row public.record_change_action_registry%ROWTYPE;
  decision_row public.record_change_decisions%ROWTYPE;
  variant_row public.product_variants%ROWTYPE;
  prior_execution public.record_change_executions%ROWTYPE;
  execution_id uuid;
  next_version timestamptz;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication is required' USING ERRCODE='42501'; END IF;
  IF _idempotency_key IS NULL OR char_length(_idempotency_key) NOT BETWEEN 8 AND 160 THEN
    RAISE EXCEPTION 'A valid execution idempotency key is required';
  END IF;

  SELECT * INTO req FROM public.record_change_requests WHERE id=_request_id FOR UPDATE;
  IF NOT FOUND OR req.scope_kind<>'business' OR req.operation<>'edit' THEN
    RAISE EXCEPTION 'Variant change request not found';
  END IF;
  SELECT * INTO prior_execution FROM public.record_change_executions
   WHERE request_id=_request_id AND idempotency_key=_idempotency_key;
  IF FOUND THEN RETURN prior_execution.id; END IF;

  SELECT * INTO decision_row FROM public.record_change_decisions
   WHERE request_id=_request_id AND decision='approved'
   ORDER BY created_at DESC LIMIT 1;
  IF NOT FOUND THEN RAISE EXCEPTION 'An approved decision is required before execution' USING ERRCODE='42501'; END IF;
  IF decision_row.actor_id<>auth.uid() THEN
    RAISE EXCEPTION 'The approving authority must execute this variant change' USING ERRCODE='42501';
  END IF;

  SELECT * INTO action_row FROM public.record_change_action_registry WHERE id=req.action_id;
  IF NOT FOUND OR NOT action_row.is_active OR action_row.handler_key<>'inventory.variant.edit' THEN
    RAISE EXCEPTION 'Variant change handler is not active' USING ERRCODE='42501';
  END IF;
  IF COALESCE(public.business_role_rank(req.business_id,auth.uid()),0)<80
     OR NOT public.has_permission(req.business_id,'inventory.edit') THEN
    RAISE EXCEPTION 'Current authority does not have permission to execute this change' USING ERRCODE='42501';
  END IF;
  IF req.proposed_snapshot ? 'purchase_price'
     AND NOT public.has_permission(req.business_id,'other.purchase_price') THEN
    RAISE EXCEPTION 'Purchase-price permission is required to execute this change' USING ERRCODE='42501';
  END IF;

  SELECT * INTO variant_row FROM public.product_variants
   WHERE id=req.source_record_id AND business_id=req.business_id
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Variant no longer exists in this business'; END IF;

  IF variant_row.updated_at::text<>req.source_version THEN
    INSERT INTO public.record_change_executions(
      request_id,decision_id,handler_key,outcome,source_version_before,
      failure_code,failure_detail,idempotency_key,executed_by
    ) VALUES (
      req.id,decision_row.id,action_row.handler_key,'stale',variant_row.updated_at::text,
      'stale_source','The variant changed after this request was submitted. Submit a new request.',_idempotency_key,auth.uid()
    ) RETURNING id INTO execution_id;
    RETURN execution_id;
  END IF;

  UPDATE public.product_variants SET
    name=CASE WHEN req.proposed_snapshot ? 'name' THEN req.proposed_snapshot->>'name' ELSE name END,
    barcode=CASE WHEN req.proposed_snapshot ? 'barcode' THEN nullif(req.proposed_snapshot->>'barcode','') ELSE barcode END,
    unit=CASE WHEN req.proposed_snapshot ? 'unit' THEN req.proposed_snapshot->>'unit' ELSE unit END,
    selling_price=CASE WHEN req.proposed_snapshot ? 'selling_price' THEN (req.proposed_snapshot->>'selling_price')::numeric ELSE selling_price END,
    purchase_price=CASE WHEN req.proposed_snapshot ? 'purchase_price' THEN (req.proposed_snapshot->>'purchase_price')::numeric ELSE purchase_price END,
    mrp=CASE WHEN req.proposed_snapshot ? 'mrp' THEN (req.proposed_snapshot->>'mrp')::numeric ELSE mrp END,
    wholesale_price=CASE WHEN req.proposed_snapshot ? 'wholesale_price' THEN (req.proposed_snapshot->>'wholesale_price')::numeric ELSE wholesale_price END,
    reorder_level=CASE WHEN req.proposed_snapshot ? 'reorder_level' THEN (req.proposed_snapshot->>'reorder_level')::numeric ELSE reorder_level END,
    model_code=CASE WHEN req.proposed_snapshot ? 'model_code' THEN nullif(req.proposed_snapshot->>'model_code','') ELSE model_code END,
    catalogue_notes=CASE WHEN req.proposed_snapshot ? 'catalogue_notes' THEN req.proposed_snapshot->>'catalogue_notes' ELSE catalogue_notes END
   WHERE id=variant_row.id AND business_id=req.business_id
   RETURNING updated_at INTO next_version;

  INSERT INTO public.record_change_executions(
    request_id,decision_id,handler_key,outcome,source_version_before,
    source_version_after,result_record_id,idempotency_key,executed_by
  ) VALUES (
    req.id,decision_row.id,action_row.handler_key,'executed',variant_row.updated_at::text,
    next_version::text,variant_row.id,_idempotency_key,auth.uid()
  ) RETURNING id INTO execution_id;
  RETURN execution_id;
END;
$fn$;

REVOKE ALL ON FUNCTION public.request_product_variant_change(uuid,uuid,jsonb,text,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.request_product_variant_change(uuid,uuid,jsonb,text,text) TO authenticated;
REVOKE ALL ON FUNCTION public.execute_product_variant_change(uuid,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.execute_product_variant_change(uuid,text) TO authenticated;

COMMENT ON FUNCTION public.request_product_variant_change(uuid,uuid,jsonb,text,text) IS
  'Typed product-variant edit request. SKU identity, size master, active state, media, stock and Auraluxe mappings are excluded; purchase price requires its existing permission.';
COMMENT ON FUNCTION public.execute_product_variant_change(uuid,text) IS
  'Executes an approved typed variant master-data edit with optimistic-version validation and append-only evidence. Does not modify SKU identity, size master, active state or stock.';
