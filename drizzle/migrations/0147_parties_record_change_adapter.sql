-- 0147: typed party edit/deactivation adapter for the universal approval ledger.
-- This adapter is deliberately inactive until the approval UI is connected.
-- It never hard-deletes a party and never mutates WhatsApp consent or credit fields.

INSERT INTO public.record_change_action_registry
  (scope_kind,domain_code,action_code,operation,handler_key,payload_version,permission_key,is_active)
VALUES
  ('business','parties','customer_edit','edit','parties.customer.edit',1,'customers.edit',false),
  ('business','parties','supplier_edit','edit','parties.supplier.edit',1,'suppliers.edit',false),
  ('business','parties','customer_delete','delete','parties.customer.deactivate',1,'customers.delete',false),
  ('business','parties','supplier_delete','delete','parties.supplier.deactivate',1,'suppliers.delete',false)
ON CONFLICT (scope_kind,domain_code,action_code) DO NOTHING;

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
  action_code text;
  request_id uuid;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication is required' USING ERRCODE='42501';
  END IF;
  IF _operation NOT IN ('edit','delete') THEN
    RAISE EXCEPTION 'Party changes support edit or approved deactivation only';
  END IF;
  IF _reason IS NULL OR char_length(btrim(_reason)) NOT BETWEEN 3 AND 1000 THEN
    RAISE EXCEPTION 'A reason between 3 and 1000 characters is required';
  END IF;
  IF _idempotency_key IS NULL OR char_length(_idempotency_key) NOT BETWEEN 8 AND 160 THEN
    RAISE EXCEPTION 'A valid idempotency key is required';
  END IF;

  SELECT * INTO party_row
  FROM public.parties
  WHERE id=_party_id AND business_id=_business_id
  FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Party record not found in this business'; END IF;

  IF _operation='edit' THEN
    IF _proposed IS NULL OR jsonb_typeof(_proposed)<>'object'
       OR _proposed='{}'::jsonb
       OR EXISTS (
         SELECT 1 FROM jsonb_object_keys(_proposed) k
         WHERE k NOT IN ('name','phone','email','address','pan_vat_number','category')
       ) THEN
      RAISE EXCEPTION 'Party edit contains unsupported or empty fields';
    END IF;
    IF _proposed ? 'name' AND (jsonb_typeof(_proposed->'name')<>'string' OR char_length(btrim(_proposed->>'name')) NOT BETWEEN 1 AND 200) THEN
      RAISE EXCEPTION 'Party name must contain 1 to 200 characters';
    END IF;
    IF _proposed ? 'phone' AND (jsonb_typeof(_proposed->'phone')<>'string' OR char_length(_proposed->>'phone')>50) THEN
      RAISE EXCEPTION 'Party phone is invalid';
    END IF;
    IF _proposed ? 'email' AND (jsonb_typeof(_proposed->'email')<>'string' OR char_length(_proposed->>'email')>254) THEN
      RAISE EXCEPTION 'Party email is invalid';
    END IF;
    IF _proposed ? 'address' AND (jsonb_typeof(_proposed->'address')<>'string' OR char_length(_proposed->>'address')>500) THEN
      RAISE EXCEPTION 'Party address is invalid';
    END IF;
    IF _proposed ? 'pan_vat_number' AND (jsonb_typeof(_proposed->'pan_vat_number')<>'string' OR char_length(_proposed->>'pan_vat_number')>50) THEN
      RAISE EXCEPTION 'Party PAN/VAT number is invalid';
    END IF;
    IF _proposed ? 'category' AND (jsonb_typeof(_proposed->'category')<>'string' OR char_length(_proposed->>'category')>60) THEN
      RAISE EXCEPTION 'Party category is invalid';
    END IF;
  ELSIF _proposed IS NOT NULL THEN
    RAISE EXCEPTION 'Deactivation requests cannot contain an edit payload';
  END IF;

  action_code := CASE party_row.kind
    WHEN 'customer' THEN 'customer_'||_operation
    WHEN 'supplier' THEN 'supplier_'||_operation
    ELSE NULL
  END;
  IF action_code IS NULL THEN RAISE EXCEPTION 'Unsupported party kind'; END IF;

  SELECT * INTO action_row
  FROM public.record_change_action_registry
  WHERE scope_kind='business' AND domain_code='parties'
    AND action_code=action_code AND operation=_operation AND is_active;
  IF NOT FOUND THEN RAISE EXCEPTION 'Party approval action is not active'; END IF;

  SELECT * INTO existing_request
  FROM public.record_change_requests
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
    'is_active',party_row.is_active,'updated_at',party_row.updated_at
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

CREATE OR REPLACE FUNCTION public.execute_party_record_change(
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
  party_row public.parties%ROWTYPE;
  prior_execution public.record_change_executions%ROWTYPE;
  execution_id uuid;
  next_version timestamptz;
  next_snapshot jsonb;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication is required' USING ERRCODE='42501'; END IF;
  IF _idempotency_key IS NULL OR char_length(_idempotency_key) NOT BETWEEN 8 AND 160 THEN
    RAISE EXCEPTION 'A valid execution idempotency key is required';
  END IF;

  SELECT * INTO req FROM public.record_change_requests WHERE id=_request_id FOR UPDATE;
  IF NOT FOUND OR req.scope_kind<>'business' OR req.operation NOT IN ('edit','delete') THEN
    RAISE EXCEPTION 'Party change request not found';
  END IF;

  SELECT * INTO prior_execution
  FROM public.record_change_executions
  WHERE request_id=_request_id AND idempotency_key=_idempotency_key;
  IF FOUND THEN RETURN prior_execution.id; END IF;

  SELECT * INTO decision_row
  FROM public.record_change_decisions
  WHERE request_id=_request_id AND decision='approved'
  ORDER BY created_at DESC LIMIT 1;
  IF NOT FOUND THEN RAISE EXCEPTION 'An approved decision is required before execution' USING ERRCODE='42501'; END IF;
  IF decision_row.actor_id<>auth.uid() THEN
    RAISE EXCEPTION 'The approving authority must execute this party change' USING ERRCODE='42501';
  END IF;

  SELECT * INTO action_row FROM public.record_change_action_registry WHERE id=req.action_id;
  IF NOT FOUND OR NOT action_row.is_active THEN RAISE EXCEPTION 'Party change handler is not active' USING ERRCODE='42501'; END IF;
  IF COALESCE(public.business_role_rank(req.business_id,auth.uid()),0)<80
     OR NOT public.has_permission(req.business_id,action_row.permission_key) THEN
    RAISE EXCEPTION 'Current authority does not have permission to execute this change' USING ERRCODE='42501';
  END IF;

  SELECT * INTO party_row
  FROM public.parties
  WHERE id=req.source_record_id AND business_id=req.business_id
  FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Party record no longer exists in this business'; END IF;

  IF party_row.updated_at::text<>req.source_version THEN
    INSERT INTO public.record_change_executions(
      request_id,decision_id,handler_key,outcome,source_version_before,
      failure_code,failure_detail,idempotency_key,executed_by
    ) VALUES (
      req.id,decision_row.id,action_row.handler_key,'stale',party_row.updated_at::text,
      'stale_source','The party changed after this request was submitted. Submit a new request.',_idempotency_key,auth.uid()
    ) RETURNING id INTO execution_id;
    RETURN execution_id;
  END IF;

  IF req.operation='edit' THEN
    UPDATE public.parties SET
      name=CASE WHEN req.proposed_snapshot ? 'name' THEN req.proposed_snapshot->>'name' ELSE name END,
      phone=CASE WHEN req.proposed_snapshot ? 'phone' THEN req.proposed_snapshot->>'phone' ELSE phone END,
      email=CASE WHEN req.proposed_snapshot ? 'email' THEN req.proposed_snapshot->>'email' ELSE email END,
      address=CASE WHEN req.proposed_snapshot ? 'address' THEN req.proposed_snapshot->>'address' ELSE address END,
      pan_vat_number=CASE WHEN req.proposed_snapshot ? 'pan_vat_number' THEN req.proposed_snapshot->>'pan_vat_number' ELSE pan_vat_number END,
      category=CASE WHEN req.proposed_snapshot ? 'category' THEN req.proposed_snapshot->>'category' ELSE category END
    WHERE id=party_row.id AND business_id=req.business_id
    RETURNING updated_at INTO next_version;
  ELSE
    UPDATE public.parties SET is_active=false
    WHERE id=party_row.id AND business_id=req.business_id AND is_active=true
    RETURNING updated_at INTO next_version;
    IF next_version IS NULL THEN
      RAISE EXCEPTION 'Party is already inactive; no duplicate deactivation was applied';
    END IF;
  END IF;

  SELECT jsonb_build_object(
    'id',p.id,'kind',p.kind,'name',p.name,'phone',p.phone,'email',p.email,
    'address',p.address,'pan_vat_number',p.pan_vat_number,'category',p.category,
    'is_active',p.is_active,'updated_at',p.updated_at
  ) INTO next_snapshot
  FROM public.parties p WHERE p.id=party_row.id AND p.business_id=req.business_id;

  INSERT INTO public.record_change_executions(
    request_id,decision_id,handler_key,outcome,source_version_before,
    source_version_after,result_record_id,idempotency_key,executed_by
  ) VALUES (
    req.id,decision_row.id,action_row.handler_key,'executed',party_row.updated_at::text,
    next_version::text,party_row.id,_idempotency_key,auth.uid()
  ) RETURNING id INTO execution_id;

  RETURN execution_id;
END;
$fn$;

-- A peer with the same authority rank may approve, provided the identities differ
-- and the reviewer retains the registered permission. This supports independent
-- owner-to-owner review without creating an impossible "higher than owner" tier.
CREATE OR REPLACE FUNCTION public.guard_record_change_decision_insert()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $fn$
DECLARE
  req public.record_change_requests%ROWTYPE;
  registry public.record_change_action_registry%ROWTYPE;
  requester_rank smallint;
  reviewer_rank smallint;
BEGIN
  IF auth.uid() IS NULL OR NEW.actor_id IS DISTINCT FROM auth.uid() THEN
    RAISE EXCEPTION 'Authenticated reviewer identity is required' USING ERRCODE='42501';
  END IF;
  SELECT * INTO req FROM public.record_change_requests WHERE id=NEW.request_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Record-change request not found'; END IF;
  IF NEW.decision='withdrawn' THEN
    IF req.requested_by<>auth.uid() THEN
      RAISE EXCEPTION 'Only the requester can withdraw a request' USING ERRCODE='42501';
    END IF;
  ELSE
    IF req.requested_by=auth.uid() THEN
      RAISE EXCEPTION 'Requesters cannot approve or reject their own request' USING ERRCODE='42501';
    END IF;
    IF req.scope_kind='business' THEN
      SELECT * INTO registry FROM public.record_change_action_registry WHERE id=req.action_id;
      reviewer_rank := COALESCE(public.business_role_rank(req.business_id,auth.uid()),0);
      requester_rank := COALESCE(public.business_role_rank(req.business_id,req.requested_by),0);
      IF reviewer_rank<80 OR reviewer_rank<requester_rank
         OR NOT public.has_permission(req.business_id,registry.permission_key) THEN
        RAISE EXCEPTION 'An independent reviewer with equal or higher authority and the action permission is required' USING ERRCODE='42501';
      END IF;
      IF req.branch_id IS NOT NULL AND NOT public.can_access_branch(req.business_id,req.branch_id) THEN
        RAISE EXCEPTION 'Reviewer does not have access to the source branch' USING ERRCODE='42501';
      END IF;
    ELSE
      IF NOT rental_private.has_role(req.workspace_id,'owner') THEN
        RAISE EXCEPTION 'Only the rental workspace owner can review requests' USING ERRCODE='42501';
      END IF;
    END IF;
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.record_change_decisions d
    WHERE d.request_id=NEW.request_id AND d.decision IN ('approved','rejected','withdrawn')
  ) THEN
    RAISE EXCEPTION 'This request already has a final decision' USING ERRCODE='23505';
  END IF;
  RETURN NEW;
END;
$fn$;

REVOKE ALL ON FUNCTION public.request_party_record_change(uuid,uuid,text,jsonb,text,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.request_party_record_change(uuid,uuid,text,jsonb,text,text) TO authenticated;
REVOKE ALL ON FUNCTION public.execute_party_record_change(uuid,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.execute_party_record_change(uuid,text) TO authenticated;
REVOKE ALL ON FUNCTION public.guard_record_change_decision_insert() FROM PUBLIC,anon,authenticated;

COMMENT ON FUNCTION public.request_party_record_change(uuid,uuid,text,jsonb,text,text) IS
  'Typed party change request adapter. Captures a database-owned snapshot, maps customer/supplier permissions, and only permits a narrow allowlist of master-data fields.';
COMMENT ON FUNCTION public.execute_party_record_change(uuid,text) IS
  'Executes an approved party edit or soft-deactivation with optimistic-version validation and append-only execution evidence. Never hard-deletes a party.';
