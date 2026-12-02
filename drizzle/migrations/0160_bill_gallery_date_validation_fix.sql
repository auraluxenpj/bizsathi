-- 0160: correct the Bill Gallery date validation to use portable digit classes.

CREATE OR REPLACE FUNCTION public.request_bill_meta_change(
  _business_id uuid,
  _bill_id uuid,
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
  bill_row public.business_bills%ROWTYPE;
  action_row public.record_change_action_registry%ROWTYPE;
  existing_request public.record_change_requests%ROWTYPE;
  source_snapshot jsonb;
  request_id uuid;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication is required' USING ERRCODE='42501'; END IF;
  IF _reason IS NULL OR char_length(btrim(_reason)) NOT BETWEEN 3 AND 1000 THEN
    RAISE EXCEPTION 'A reason between 3 and 1000 characters is required';
  END IF;
  IF _idempotency_key IS NULL OR char_length(_idempotency_key) NOT BETWEEN 8 AND 160 THEN
    RAISE EXCEPTION 'A valid idempotency key is required';
  END IF;
  IF _proposed IS NULL OR jsonb_typeof(_proposed)<>'object' OR _proposed='{}'::jsonb
     OR EXISTS (
       SELECT 1 FROM jsonb_object_keys(_proposed) k
       WHERE k NOT IN ('caption','bill_date')
     ) THEN
    RAISE EXCEPTION 'Bill metadata edit contains unsupported or empty fields';
  END IF;
  IF _proposed ? 'caption'
     AND (jsonb_typeof(_proposed->'caption')<>'string'
       OR char_length(_proposed->>'caption')>200) THEN
    RAISE EXCEPTION 'Bill caption must be at most 200 characters';
  END IF;
  IF _proposed ? 'bill_date'
     AND (jsonb_typeof(_proposed->'bill_date')<>'string'
       OR (_proposed->>'bill_date') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$') THEN
    RAISE EXCEPTION 'Bill date must be an ISO calendar date';
  END IF;

  SELECT * INTO bill_row FROM public.business_bills
  WHERE id=_bill_id AND business_id=_business_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Bill not found in this business'; END IF;
  IF NOT public.has_permission(_business_id,'features.business_cards')
     OR NOT public.has_business_role(_business_id,'staff')
     OR (bill_row.created_by<>auth.uid() AND NOT public.has_business_role(_business_id,'admin')) THEN
    RAISE EXCEPTION 'Only an authorized uploader or administrator can request this bill change' USING ERRCODE='42501';
  END IF;

  SELECT * INTO action_row FROM public.record_change_action_registry
  WHERE scope_kind='business' AND domain_code='workspace'
    AND action_code='bill_meta_edit' AND operation='edit' AND is_active;
  IF NOT FOUND THEN RAISE EXCEPTION 'Bill metadata approval action is not active'; END IF;

  SELECT * INTO existing_request FROM public.record_change_requests
  WHERE scope_kind='business' AND business_id=_business_id
    AND requested_by=auth.uid() AND idempotency_key=_idempotency_key;
  IF FOUND THEN
    IF existing_request.source_record_id<>_bill_id
       OR existing_request.action_id<>action_row.id
       OR existing_request.proposed_snapshot IS DISTINCT FROM _proposed THEN
      RAISE EXCEPTION 'Idempotency key was already used for a different bill change';
    END IF;
    RETURN existing_request.id;
  END IF;

  source_snapshot:=jsonb_build_object(
    'id',bill_row.id,'business_id',bill_row.business_id,
    'storage_path',bill_row.storage_path,'caption',bill_row.caption,
    'bill_date',bill_row.bill_date,'mime_type',bill_row.mime_type,
    'size_bytes',bill_row.size_bytes,'created_by',bill_row.created_by,
    'created_at',bill_row.created_at,'updated_at',bill_row.updated_at
  );

  INSERT INTO public.record_change_requests(
    scope_kind,business_id,action_id,source_record_id,source_version,
    operation,reason,source_snapshot,proposed_snapshot,requested_by,idempotency_key
  ) VALUES (
    'business',_business_id,action_row.id,_bill_id,bill_row.updated_at::text,
    'edit',btrim(_reason),source_snapshot,_proposed,auth.uid(),_idempotency_key
  ) RETURNING id INTO request_id;
  RETURN request_id;
END;
$fn$;

