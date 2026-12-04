-- Tracked party edit/deactivation adapter. Existing party updates require approved execution context.
BEGIN;

CREATE SCHEMA IF NOT EXISTS record_change_private;
REVOKE ALL ON SCHEMA record_change_private FROM PUBLIC,anon,authenticated;

CREATE TABLE IF NOT EXISTS record_change_private.party_change_execution_context (
  backend_pid integer NOT NULL,
  transaction_id bigint NOT NULL,
  party_id uuid NOT NULL,
  request_id uuid NOT NULL,
  actor_id uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY (backend_pid,transaction_id,party_id)
);
REVOKE ALL ON record_change_private.party_change_execution_context FROM PUBLIC,anon,authenticated;

CREATE OR REPLACE FUNCTION public.guard_party_approved_change()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=''
AS $function$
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
$function$;

DROP TRIGGER IF EXISTS parties_approval_guard ON public.parties;
CREATE TRIGGER parties_approval_guard
BEFORE UPDATE ON public.parties
FOR EACH ROW EXECUTE FUNCTION public.guard_party_approved_change();

CREATE OR REPLACE FUNCTION public.guard_party_record_change_request_insert()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=''
AS $function$
DECLARE
  action_row public.record_change_action_registry%ROWTYPE;
  party_kind text;
  expected_action text;
BEGIN
  SELECT * INTO action_row FROM public.record_change_action_registry WHERE id=NEW.action_id;
  IF NOT FOUND OR action_row.domain_code<>'parties' THEN RETURN NEW; END IF;
  SELECT kind INTO party_kind FROM public.parties
  WHERE id=NEW.source_record_id AND business_id=NEW.business_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Party source record is outside this business' USING ERRCODE='42501'; END IF;
  IF party_kind='customer' THEN
    expected_action:=CASE WHEN NEW.operation='edit' AND NEW.proposed_snapshot ? 'credit_limit'
      THEN 'customer_credit_limit_edit' ELSE 'customer_'||NEW.operation END;
    IF NOT public.has_permission(NEW.business_id,'customers.view') THEN
      RAISE EXCEPTION 'Customer view permission is required to request a contact change' USING ERRCODE='42501';
    END IF;
  ELSIF party_kind='supplier' THEN
    expected_action:='supplier_'||NEW.operation;
    IF NOT public.has_permission(NEW.business_id,'suppliers.view') THEN
      RAISE EXCEPTION 'Supplier view permission is required to request a contact change' USING ERRCODE='42501';
    END IF;
  ELSE
    RAISE EXCEPTION 'Unsupported party kind';
  END IF;
  IF action_row.action_code<>expected_action THEN
    RAISE EXCEPTION 'Party action does not match the source record kind' USING ERRCODE='42501';
  END IF;
  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS record_change_party_request_source ON public.record_change_requests;
CREATE TRIGGER record_change_party_request_source
BEFORE INSERT ON public.record_change_requests
FOR EACH ROW EXECUTE FUNCTION public.guard_party_record_change_request_insert();

CREATE OR REPLACE FUNCTION public.guard_party_deactivation_decision_insert()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=''
AS $function$
DECLARE
  req public.record_change_requests%ROWTYPE;
  action_row public.record_change_action_registry%ROWTYPE;
  party_kind text;
BEGIN
  IF NEW.decision<>'approved' THEN RETURN NEW; END IF;
  SELECT * INTO req FROM public.record_change_requests WHERE id=NEW.request_id;
  IF NOT FOUND OR req.scope_kind<>'business' OR req.operation<>'delete' THEN RETURN NEW; END IF;
  SELECT * INTO action_row FROM public.record_change_action_registry WHERE id=req.action_id;
  IF NOT FOUND OR action_row.domain_code<>'parties' THEN RETURN NEW; END IF;
  SELECT kind INTO party_kind FROM public.parties
  WHERE id=req.source_record_id AND business_id=req.business_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Party source record no longer exists'; END IF;
  IF party_kind='customer' AND NOT public.has_permission(req.business_id,'customers.edit') THEN
    RAISE EXCEPTION 'Customer edit permission is also required to execute an approved deactivation' USING ERRCODE='42501';
  ELSIF party_kind='supplier' AND NOT public.has_permission(req.business_id,'suppliers.edit') THEN
    RAISE EXCEPTION 'Supplier edit permission is also required to execute an approved deactivation' USING ERRCODE='42501';
  END IF;
  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS record_change_party_deactivation_permission ON public.record_change_decisions;
CREATE TRIGGER record_change_party_deactivation_permission
BEFORE INSERT ON public.record_change_decisions
FOR EACH ROW EXECUTE FUNCTION public.guard_party_deactivation_decision_insert();

CREATE OR REPLACE FUNCTION public.can_read_record_change_request(_request_id uuid)
RETURNS boolean
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path=''
AS $function$
DECLARE
  req public.record_change_requests%ROWTYPE;
  action_row public.record_change_action_registry%ROWTYPE;
  party_kind text;
  actor_rank smallint;
BEGIN
  IF auth.uid() IS NULL THEN RETURN false; END IF;
  SELECT * INTO req FROM public.record_change_requests WHERE id=_request_id;
  IF NOT FOUND THEN RETURN false; END IF;
  IF req.scope_kind='business' THEN
    actor_rank:=COALESCE(public.business_role_rank(req.business_id,auth.uid()),0);
    IF actor_rank<=0
       OR (req.requested_by<>auth.uid() AND actor_rank<50)
       OR (req.branch_id IS NOT NULL AND NOT public.can_access_branch(req.business_id,req.branch_id)) THEN
      RETURN false;
    END IF;
    SELECT * INTO action_row FROM public.record_change_action_registry WHERE id=req.action_id;
    IF NOT FOUND THEN RETURN false; END IF;
    IF action_row.domain_code='parties' THEN
      SELECT kind INTO party_kind FROM public.parties
      WHERE id=req.source_record_id AND business_id=req.business_id;
      IF NOT FOUND THEN RETURN false; END IF;
      IF party_kind='customer' THEN RETURN public.has_permission(req.business_id,'customers.view'); END IF;
      IF party_kind='supplier' THEN RETURN public.has_permission(req.business_id,'suppliers.view'); END IF;
      RETURN false;
    END IF;
    RETURN false;
  ELSIF req.scope_kind='rental_workspace' THEN
    IF NOT rental_private.is_member(req.workspace_id) THEN RETURN false; END IF;
    RETURN req.requested_by=auth.uid()
      OR rental_private.has_role(req.workspace_id,'accountant');
  END IF;
  RETURN false;
END;
$function$;
REVOKE ALL ON FUNCTION public.can_read_record_change_request(uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.can_read_record_change_request(uuid) TO authenticated;

CREATE OR REPLACE FUNCTION public.request_party_record_change(
  _business_id uuid,_party_id uuid,_operation text,_proposed jsonb,_reason text,_idempotency_key text
) RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=''
AS $function$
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
         SELECT 1 FROM jsonb_object_keys(_proposed) AS keys(key)
         WHERE key NOT IN ('name','phone','email','address','pan_vat_number','category','credit_limit')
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
      v_action_code:='customer_credit_limit_edit';
    ELSE
      IF _proposed ? 'name' AND (jsonb_typeof(_proposed->'name')<>'string' OR char_length(btrim(_proposed->>'name')) NOT BETWEEN 1 AND 200) THEN RAISE EXCEPTION 'Party name must contain 1 to 200 characters'; END IF;
      IF _proposed ? 'phone' AND (jsonb_typeof(_proposed->'phone')<>'string' OR char_length(_proposed->>'phone')>50) THEN RAISE EXCEPTION 'Party phone is invalid'; END IF;
      IF _proposed ? 'email' AND (jsonb_typeof(_proposed->'email')<>'string' OR char_length(_proposed->>'email')>254) THEN RAISE EXCEPTION 'Party email is invalid'; END IF;
      IF _proposed ? 'address' AND (jsonb_typeof(_proposed->'address')<>'string' OR char_length(_proposed->>'address')>500) THEN RAISE EXCEPTION 'Party address is invalid'; END IF;
      IF _proposed ? 'pan_vat_number' AND (jsonb_typeof(_proposed->'pan_vat_number')<>'string' OR char_length(_proposed->>'pan_vat_number')>50) THEN RAISE EXCEPTION 'Party PAN/VAT number is invalid'; END IF;
      IF _proposed ? 'category' AND (jsonb_typeof(_proposed->'category')<>'string' OR char_length(_proposed->>'category')>60) THEN RAISE EXCEPTION 'Party category is invalid'; END IF;
      v_action_code:=CASE party_row.kind WHEN 'customer' THEN 'customer_edit' WHEN 'supplier' THEN 'supplier_edit' ELSE NULL END;
    END IF;
  ELSE
    IF _proposed IS NOT NULL THEN RAISE EXCEPTION 'Deactivation requests cannot contain an edit payload'; END IF;
    v_action_code:=CASE party_row.kind WHEN 'customer' THEN 'customer_delete' WHEN 'supplier' THEN 'supplier_delete' ELSE NULL END;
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

  source_snapshot:=jsonb_build_object(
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
$function$;

CREATE OR REPLACE FUNCTION public.execute_party_record_change(_request_id uuid,_idempotency_key text)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=''
AS $function$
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
$function$;

CREATE OR REPLACE FUNCTION public.list_party_record_change_requests(_business_id uuid)
RETURNS TABLE(
  request_id uuid,source_record_id uuid,operation text,reason text,
  source_snapshot jsonb,proposed_snapshot jsonb,requested_by uuid,requested_at timestamptz,
  decision text,decision_reason text,decided_by uuid,decided_at timestamptz,
  execution_id uuid,execution_outcome text,executed_at timestamptz
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path=''
AS $function$
DECLARE actor_rank smallint;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication is required' USING ERRCODE='42501'; END IF;
  actor_rank:=COALESCE(public.business_role_rank(_business_id,auth.uid()),0);
  IF actor_rank<=0 THEN RAISE EXCEPTION 'Active business membership is required' USING ERRCODE='42501'; END IF;
  RETURN QUERY
  SELECT r.id,r.source_record_id,r.operation,r.reason,r.source_snapshot,r.proposed_snapshot,
    r.requested_by,r.created_at,COALESCE(d.decision,'pending'::text),
    d.decision_reason,d.actor_id,d.created_at,e.id,e.outcome,e.created_at
  FROM public.record_change_requests r
  JOIN public.record_change_action_registry a ON a.id=r.action_id
  JOIN public.parties p ON p.id=r.source_record_id AND p.business_id=r.business_id
  LEFT JOIN LATERAL (
    SELECT x.decision,x.decision_reason,x.actor_id,x.created_at
    FROM public.record_change_decisions x WHERE x.request_id=r.id
    ORDER BY x.created_at DESC,x.id DESC LIMIT 1
  ) d ON true
  LEFT JOIN LATERAL (
    SELECT x.id,x.outcome,x.created_at
    FROM public.record_change_executions x WHERE x.request_id=r.id
    ORDER BY x.created_at DESC,x.id DESC LIMIT 1
  ) e ON true
  WHERE r.scope_kind='business' AND r.business_id=_business_id
    AND a.domain_code='parties'
    AND (r.requested_by=auth.uid() OR actor_rank>=50)
    AND (r.branch_id IS NULL OR public.can_access_branch(r.business_id,r.branch_id))
    AND CASE p.kind
      WHEN 'customer' THEN public.has_permission(_business_id,'customers.view')
      WHEN 'supplier' THEN public.has_permission(_business_id,'suppliers.view')
      ELSE false
    END
  ORDER BY r.created_at DESC,r.id DESC LIMIT 200;
END;
$function$;

-- Activate only the party actions whose request, decision, execution, guard and read adapters are now tracked.
UPDATE public.record_change_action_registry
SET is_active=true
WHERE scope_kind='business' AND domain_code='parties'
  AND (action_code,operation,handler_key,permission_key) IN (
    ('customer_edit','edit','parties.customer.edit','customers.edit'),
    ('customer_credit_limit_edit','edit','parties.customer.credit_limit','customers.edit'),
    ('customer_delete','delete','parties.customer.deactivate','customers.delete'),
    ('supplier_edit','edit','parties.supplier.edit','suppliers.edit'),
    ('supplier_delete','delete','parties.supplier.deactivate','suppliers.delete')
  );

REVOKE ALL ON FUNCTION public.guard_party_approved_change() FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.guard_party_record_change_request_insert() FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.guard_party_deactivation_decision_insert() FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.request_party_record_change(uuid,uuid,text,jsonb,text,text) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.execute_party_record_change(uuid,text) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.list_party_record_change_requests(uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.request_party_record_change(uuid,uuid,text,jsonb,text,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.execute_party_record_change(uuid,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.list_party_record_change_requests(uuid) TO authenticated;

COMMIT;
