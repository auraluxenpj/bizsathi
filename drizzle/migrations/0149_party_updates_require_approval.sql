-- 0149: close direct parties UPDATE bypasses and route customer credit-limit changes through approval.
-- SECURITY DEFINER typed execution RPCs use a private transaction-bound capability row;
-- authenticated PostgREST clients receive no UPDATE grant and no UPDATE RLS policy.

INSERT INTO public.record_change_action_registry
  (scope_kind,domain_code,action_code,operation,handler_key,payload_version,permission_key,is_active)
VALUES
  ('business','parties','customer_credit_limit_edit','edit','parties.customer.credit_limit',1,'customers.edit',false)
ON CONFLICT (scope_kind,domain_code,action_code) DO NOTHING;

CREATE SCHEMA IF NOT EXISTS record_change_private;
REVOKE ALL ON SCHEMA record_change_private FROM PUBLIC,anon,authenticated,service_role;
CREATE TABLE IF NOT EXISTS record_change_private.party_change_execution_context (
  backend_pid integer NOT NULL,
  transaction_id bigint NOT NULL,
  party_id uuid NOT NULL,
  request_id uuid NOT NULL,
  actor_id uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY (backend_pid,transaction_id,party_id)
);
REVOKE ALL ON record_change_private.party_change_execution_context FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.guard_party_approved_change()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $fn$
BEGIN
  IF NEW.id IS DISTINCT FROM OLD.id
     OR NEW.business_id IS DISTINCT FROM OLD.business_id
     OR NEW.kind IS DISTINCT FROM OLD.kind
     OR NEW.created_at IS DISTINCT FROM OLD.created_at THEN
    RAISE EXCEPTION 'Party identity, tenant, type and creation history are immutable';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM record_change_private.party_change_execution_context c
    WHERE c.backend_pid=pg_backend_pid()
      AND c.transaction_id=txid_current()
      AND c.party_id=OLD.id
      AND c.actor_id=auth.uid()
  ) THEN
    RAISE EXCEPTION 'Existing party records can only be changed through an approved request'
      USING ERRCODE='42501';
  END IF;
  RETURN NEW;
END;
$fn$;

DROP TRIGGER IF EXISTS parties_approval_guard ON public.parties;
CREATE TRIGGER parties_approval_guard
  BEFORE UPDATE ON public.parties
  FOR EACH ROW EXECUTE FUNCTION public.guard_party_approved_change();
REVOKE UPDATE ON public.parties FROM PUBLIC,anon,authenticated;
DROP POLICY IF EXISTS parties_edit ON public.parties;
REVOKE ALL ON FUNCTION public.guard_party_approved_change() FROM PUBLIC,anon,authenticated;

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
         OR NOT public.has_permission(req.business_id,registry.permission_key)
         OR (registry.domain_code='parties' AND req.operation='delete'
             AND NOT public.has_permission(req.business_id,
               CASE req.source_snapshot->>'kind' WHEN 'customer' THEN 'customers.edit' ELSE 'suppliers.edit' END)) THEN
        RAISE EXCEPTION 'An independent reviewer with the required authority and mutation permissions is required' USING ERRCODE='42501';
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

REVOKE ALL ON FUNCTION public.guard_record_change_decision_insert() FROM PUBLIC,anon,authenticated;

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
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication is required' USING ERRCODE='42501'; END IF;
  IF _idempotency_key IS NULL OR char_length(_idempotency_key) NOT BETWEEN 8 AND 160 THEN RAISE EXCEPTION 'A valid execution idempotency key is required'; END IF;

  SELECT * INTO req FROM public.record_change_requests WHERE id=_request_id FOR UPDATE;
  IF NOT FOUND OR req.scope_kind<>'business' OR req.operation NOT IN ('edit','delete') THEN RAISE EXCEPTION 'Party change request not found'; END IF;
  SELECT * INTO prior_execution FROM public.record_change_executions
  WHERE request_id=_request_id AND idempotency_key=_idempotency_key;
  IF FOUND THEN RETURN prior_execution.id; END IF;

  SELECT * INTO decision_row FROM public.record_change_decisions
  WHERE request_id=_request_id AND decision='approved'
  ORDER BY created_at DESC LIMIT 1;
  IF NOT FOUND THEN RAISE EXCEPTION 'An approved decision is required before execution' USING ERRCODE='42501'; END IF;
  IF decision_row.actor_id<>auth.uid() THEN RAISE EXCEPTION 'The approving authority must execute this party change' USING ERRCODE='42501'; END IF;

  SELECT * INTO action_row FROM public.record_change_action_registry WHERE id=req.action_id;
  IF NOT FOUND OR NOT action_row.is_active THEN RAISE EXCEPTION 'Party change handler is not active' USING ERRCODE='42501'; END IF;
  IF COALESCE(public.business_role_rank(req.business_id,auth.uid()),0)<80
     OR NOT public.has_permission(req.business_id,action_row.permission_key)
     OR (req.operation='delete' AND NOT public.has_permission(req.business_id,CASE req.source_snapshot->>'kind' WHEN 'customer' THEN 'customers.edit' ELSE 'suppliers.edit' END)) THEN
    RAISE EXCEPTION 'Current authority does not have permission to execute this change' USING ERRCODE='42501';
  END IF;

  SELECT * INTO party_row FROM public.parties
  WHERE id=req.source_record_id AND business_id=req.business_id FOR UPDATE;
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

  INSERT INTO record_change_private.party_change_execution_context(backend_pid,transaction_id,party_id,request_id,actor_id)
  VALUES(pg_backend_pid(),txid_current(),party_row.id,req.id,auth.uid());

  IF req.operation='edit' AND req.proposed_snapshot ? 'credit_limit' THEN
    UPDATE public.parties SET
      credit_limit=CASE WHEN jsonb_typeof(req.proposed_snapshot->'credit_limit')='null'
        THEN NULL ELSE (req.proposed_snapshot->>'credit_limit')::numeric END
    WHERE id=party_row.id AND business_id=req.business_id
    RETURNING updated_at INTO next_version;
  ELSIF req.operation='edit' THEN
    UPDATE public.parties SET
      name=CASE WHEN req.proposed_snapshot ? 'name' THEN btrim(req.proposed_snapshot->>'name') ELSE name END,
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
    IF next_version IS NULL THEN RAISE EXCEPTION 'Party is already inactive; no duplicate deactivation was applied'; END IF;
  END IF;

  DELETE FROM record_change_private.party_change_execution_context
  WHERE backend_pid=pg_backend_pid() AND transaction_id=txid_current()
    AND party_id=party_row.id AND request_id=req.id AND actor_id=auth.uid();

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

REVOKE ALL ON FUNCTION public.request_party_record_change(uuid,uuid,text,jsonb,text,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.request_party_record_change(uuid,uuid,text,jsonb,text,text) TO authenticated;
REVOKE ALL ON FUNCTION public.execute_party_record_change(uuid,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.execute_party_record_change(uuid,text) TO authenticated;
