-- 0153: preserve the explicit edit permission prerequisite for approved party deactivation requests.
CREATE OR REPLACE FUNCTION public.request_party_record_change(
  _business_id uuid,
  _party_id uuid,
  _operation text,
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
  party_row public.parties%ROWTYPE;
  action_row public.record_change_action_registry%ROWTYPE;
  existing_request public.record_change_requests%ROWTYPE;
  source_snapshot jsonb;
  v_action_code text;
  request_id uuid;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication is required' USING ERRCODE='42501'; END IF;
  IF _operation NOT IN ('edit','delete') THEN RAISE EXCEPTION 'Party changes support edit or approved deactivation only'; END IF;
  IF _reason IS NULL OR char_length(btrim(_reason)) NOT BETWEEN 3 AND 1000 THEN RAISE EXCEPTION 'A reason between 3 and 1000 characters is required'; END IF;
  IF _idempotency_key IS NULL OR char_length(_idempotency_key) NOT BETWEEN 8 AND 160 THEN RAISE EXCEPTION 'A valid idempotency key is required'; END IF;

  SELECT * INTO party_row FROM public.parties
  WHERE id=_party_id AND business_id=_business_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Party record not found in this business'; END IF;

  IF _operation='edit' THEN
    IF _proposed IS NULL OR jsonb_typeof(_proposed)<>'object' OR _proposed='{}'::jsonb
       OR EXISTS (
         SELECT 1 FROM jsonb_object_keys(_proposed) k
         WHERE k NOT IN ('name','phone','email','address','pan_vat_number','category','credit_limit')
       ) THEN
      RAISE EXCEPTION 'Party edit contains unsupported or empty fields';
    END IF;
    IF _proposed ? 'credit_limit' THEN
      IF party_row.kind<>'customer' OR (SELECT count(*) FROM jsonb_object_keys(_proposed))<>1 THEN
        RAISE EXCEPTION 'Credit-limit changes must be submitted separately for customers';
      END IF;
      IF jsonb_typeof(_proposed->'credit_limit') NOT IN ('number','null') THEN
        RAISE EXCEPTION 'Credit limit must be a number or null';
      END IF;
      IF jsonb_typeof(_proposed->'credit_limit')='number'
         AND ((_proposed->>'credit_limit')::numeric<0
           OR (_proposed->>'credit_limit')::numeric>999999999
           OR scale((_proposed->>'credit_limit')::numeric)>2) THEN
        RAISE EXCEPTION 'Credit limit must be between 0 and 999999999 with at most two decimals';
      END IF;
      v_action_code := 'customer_credit_limit_edit';
    ELSE
      IF _proposed ? 'name' AND (jsonb_typeof(_proposed->'name')<>'string' OR char_length(btrim(_proposed->>'name')) NOT BETWEEN 1 AND 200) THEN RAISE EXCEPTION 'Party name must contain 1 to 200 characters'; END IF;
      IF _proposed ? 'phone' AND (jsonb_typeof(_proposed->'phone')<>'string' OR char_length(_proposed->>'phone')>50) THEN RAISE EXCEPTION 'Party phone is invalid'; END IF;
      IF _proposed ? 'email' AND (jsonb_typeof(_proposed->'email')<>'string' OR char_length(_proposed->>'email')>254) THEN RAISE EXCEPTION 'Party email is invalid'; END IF;
      IF _proposed ? 'address' AND (jsonb_typeof(_proposed->'address')<>'string' OR char_length(_proposed->>'address')>500) THEN RAISE EXCEPTION 'Party address is invalid'; END IF;
      IF _proposed ? 'pan_vat_number' AND (jsonb_typeof(_proposed->'pan_vat_number')<>'string' OR char_length(_proposed->>'pan_vat_number')>50) THEN RAISE EXCEPTION 'Party PAN/VAT number is invalid'; END IF;
      IF _proposed ? 'category' AND (jsonb_typeof(_proposed->'category')<>'string' OR char_length(_proposed->>'category')>60) THEN RAISE EXCEPTION 'Party category is invalid'; END IF;
      v_action_code := CASE party_row.kind WHEN 'customer' THEN 'customer_edit' WHEN 'supplier' THEN 'supplier_edit' ELSE NULL END;
    END IF;
  ELSE
    IF _proposed IS NOT NULL THEN RAISE EXCEPTION 'Deactivation requests cannot contain an edit payload'; END IF;
    v_action_code := CASE party_row.kind WHEN 'customer' THEN 'customer_delete' WHEN 'supplier' THEN 'supplier_delete' ELSE NULL END;
  END IF;
  IF v_action_code IS NULL THEN RAISE EXCEPTION 'Unsupported party kind'; END IF;
  IF _operation='delete' AND NOT public.has_permission(_business_id,CASE party_row.kind WHEN 'customer' THEN 'customers.edit' ELSE 'suppliers.edit' END) THEN
    RAISE EXCEPTION 'Deactivation also requires the matching edit permission' USING ERRCODE='42501';
  END IF;

  SELECT * INTO action_row FROM public.record_change_action_registry
  WHERE scope_kind='business' AND domain_code='parties'
    AND action_code=v_action_code AND operation=_operation AND is_active;
  IF NOT FOUND THEN RAISE EXCEPTION 'Party approval action is not active'; END IF;

  SELECT * INTO existing_request FROM public.record_change_requests
  WHERE scope_kind='business' AND business_id=_business_id
    AND requested_by=auth.uid() AND idempotency_key=_idempotency_key;
  IF FOUND THEN
    IF existing_request.source_record_id<>_party_id
       OR existing_request.operation<>_operation
       OR existing_request.action_id<>action_row.id
       OR existing_request.proposed_snapshot IS DISTINCT FROM _proposed THEN
      RAISE EXCEPTION 'Idempotency key was already used for a different party change';
    END IF;
    RETURN existing_request.id;
  END IF;

  source_snapshot := jsonb_build_object(
    'id',party_row.id,'kind',party_row.kind,'name',party_row.name,
    'phone',party_row.phone,'email',party_row.email,'address',party_row.address,
    'pan_vat_number',party_row.pan_vat_number,'category',party_row.category,
    'credit_limit',party_row.credit_limit,'is_active',party_row.is_active,
    'updated_at',party_row.updated_at
  );

  INSERT INTO public.record_change_requests(
    scope_kind,business_id,action_id,source_record_id,source_version,
    operation,reason,source_snapshot,proposed_snapshot,requested_by,idempotency_key
  ) VALUES (
    'business',_business_id,action_row.id,_party_id,party_row.updated_at::text,
    _operation,btrim(_reason),source_snapshot,_proposed,auth.uid(),_idempotency_key
  ) RETURNING id INTO request_id;
  RETURN request_id;
END;
$fn$;

