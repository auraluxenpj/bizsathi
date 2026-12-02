-- 0157: quotation edits require an independent approval; conversion remains a dedicated transition.
INSERT INTO public.record_change_action_registry
  (scope_kind,domain_code,action_code,operation,handler_key,payload_version,permission_key,is_active)
VALUES
  ('business','quotations','quotation_edit','edit','commerce.quotation.edit',1,'sales.edit',false)
ON CONFLICT (scope_kind,domain_code,action_code) DO NOTHING;

CREATE SCHEMA IF NOT EXISTS record_change_private;
REVOKE ALL ON SCHEMA record_change_private FROM PUBLIC,anon,authenticated,service_role;
CREATE TABLE IF NOT EXISTS record_change_private.quotation_change_execution_context (
  backend_pid integer NOT NULL,
  transaction_id bigint NOT NULL,
  quotation_id uuid NOT NULL,
  operation text NOT NULL CHECK(operation IN ('approved_edit','conversion')),
  request_id uuid,
  actor_id uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY(backend_pid,transaction_id,quotation_id)
);
REVOKE ALL ON record_change_private.quotation_change_execution_context FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.guard_quotation_approved_update()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $fn$
DECLARE capability record;
BEGIN
  IF NEW.id IS DISTINCT FROM OLD.id
     OR NEW.business_id IS DISTINCT FROM OLD.business_id
     OR NEW.created_at IS DISTINCT FROM OLD.created_at
     OR NEW.actor_id IS DISTINCT FROM OLD.actor_id THEN
    RAISE EXCEPTION 'Quotation identity, tenant, creator and creation history are immutable';
  END IF;
  SELECT * INTO capability
  FROM record_change_private.quotation_change_execution_context c
  WHERE c.backend_pid=pg_backend_pid()
    AND c.transaction_id=txid_current()
    AND c.quotation_id=OLD.id
    AND c.actor_id=auth.uid();
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Existing quotations can only be edited through an approved request; conversion uses its dedicated workflow'
      USING ERRCODE='42501';
  END IF;
  IF capability.operation='approved_edit' THEN
    IF capability.request_id IS NULL
       OR NOT EXISTS(
         SELECT 1 FROM public.record_change_requests r
         JOIN public.record_change_decisions d ON d.request_id=r.id
         WHERE r.id=capability.request_id
           AND r.source_record_id=OLD.id
           AND r.business_id=OLD.business_id
           AND r.operation='edit'
           AND d.decision='approved'
           AND d.actor_id=auth.uid()
       ) THEN
      RAISE EXCEPTION 'A matching approved quotation request is required' USING ERRCODE='42501';
    END IF;
    IF OLD.status='converted' OR OLD.sale_id IS NOT NULL THEN
      RAISE EXCEPTION 'Converted quotations are locked';
    END IF;
    IF NEW.revision<>OLD.revision+1 THEN
      RAISE EXCEPTION 'Quotation revision must advance exactly once';
    END IF;
  ELSIF capability.operation='conversion' THEN
    IF capability.request_id IS NOT NULL
       OR OLD.status='converted'
       OR NEW.status<>'converted'
       OR NEW.sale_id IS NULL
       OR NEW.sale_id IS NOT DISTINCT FROM OLD.sale_id
       OR NEW.revision<>OLD.revision+1
       OR NEW.request IS DISTINCT FROM OLD.request
       OR NEW.lines IS DISTINCT FROM OLD.lines
       OR NEW.total IS DISTINCT FROM OLD.total
       OR NEW.party_id IS DISTINCT FROM OLD.party_id
       OR NEW.branch_id IS DISTINCT FROM OLD.branch_id
       OR NEW.customer IS DISTINCT FROM OLD.customer THEN
      RAISE EXCEPTION 'Quotation conversion may only set the linked sale and converted state';
    END IF;
  ELSE
    RAISE EXCEPTION 'Invalid quotation execution capability' USING ERRCODE='42501';
  END IF;
  RETURN NEW;
END;
$fn$;
DROP TRIGGER IF EXISTS quotations_approval_guard ON public.quotations;
CREATE TRIGGER quotations_approval_guard
  BEFORE UPDATE ON public.quotations
  FOR EACH ROW EXECUTE FUNCTION public.guard_quotation_approved_update();
REVOKE ALL ON FUNCTION public.guard_quotation_approved_update() FROM PUBLIC,anon,authenticated;

CREATE OR REPLACE FUNCTION public.request_quotation_record_change(
  _business_id uuid,
  _quotation_id uuid,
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
  q public.quotations%ROWTYPE;
  action_row public.record_change_action_registry%ROWTYPE;
  existing_request public.record_change_requests%ROWTYPE;
  request_id uuid;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication is required' USING ERRCODE='42501'; END IF;
  IF _reason IS NULL OR char_length(btrim(_reason)) NOT BETWEEN 3 AND 1000 THEN
    RAISE EXCEPTION 'A reason between 3 and 1000 characters is required';
  END IF;
  IF _idempotency_key IS NULL OR char_length(_idempotency_key) NOT BETWEEN 8 AND 160 THEN
    RAISE EXCEPTION 'A valid idempotency key is required';
  END IF;
  IF _proposed IS NULL OR jsonb_typeof(_proposed)<>'object'
     OR (_proposed->>'id')::uuid IS DISTINCT FROM _quotation_id
     OR (_proposed->>'businessId')::uuid IS DISTINCT FROM _business_id THEN
    RAISE EXCEPTION 'Quotation request must retain its original identity and business';
  END IF;
  IF NOT public.has_business_role(_business_id,'staff')
     OR NOT public.has_permission(_business_id,'sales.edit') THEN
    RAISE EXCEPTION 'Quotation edit permission is required' USING ERRCODE='42501';
  END IF;
  SELECT * INTO q FROM public.quotations
  WHERE id=_quotation_id AND business_id=_business_id FOR UPDATE;
  IF NOT FOUND OR NOT public.can_access_branch(_business_id,q.branch_id) THEN
    RAISE EXCEPTION 'Quotation not found or branch access denied' USING ERRCODE='42501';
  END IF;
  IF q.status='converted' OR q.sale_id IS NOT NULL THEN
    RAISE EXCEPTION 'Converted quotations are locked';
  END IF;
  IF q.revision<>coalesce((_proposed->>'revision')::integer,-1) THEN
    RAISE EXCEPTION 'Quotation changed; reload before requesting approval';
  END IF;
  IF (_proposed->>'branchId')::uuid IS DISTINCT FROM q.branch_id THEN
    RAISE EXCEPTION 'Quotation branch cannot be changed through this action';
  END IF;
  SELECT * INTO action_row FROM public.record_change_action_registry
  WHERE scope_kind='business' AND domain_code='quotations'
    AND action_code='quotation_edit' AND operation='edit' AND is_active;
  IF NOT FOUND THEN RAISE EXCEPTION 'Quotation approval action is not active'; END IF;

  SELECT * INTO existing_request FROM public.record_change_requests
  WHERE scope_kind='business' AND business_id=_business_id
    AND requested_by=auth.uid() AND idempotency_key=_idempotency_key;
  IF FOUND THEN
    IF existing_request.source_record_id<>_quotation_id
       OR existing_request.action_id<>action_row.id
       OR existing_request.proposed_snapshot IS DISTINCT FROM _proposed THEN
      RAISE EXCEPTION 'Idempotency key was already used for a different quotation change';
    END IF;
    RETURN existing_request.id;
  END IF;

  INSERT INTO public.record_change_requests(
    scope_kind,business_id,branch_id,action_id,source_record_id,source_version,
    operation,reason,source_snapshot,proposed_snapshot,requested_by,idempotency_key
  ) VALUES (
    'business',_business_id,q.branch_id,action_row.id,q.id,q.revision::text,
    'edit',btrim(_reason),
    jsonb_build_object(
      'id',q.id,'business_id',q.business_id,'branch_id',q.branch_id,
      'party_id',q.party_id,'reference',q.reference,'quotation_date',q.quotation_date,
      'expires_on',q.expires_on,'status',q.status,'customer',q.customer,
      'lines',q.lines,'total',q.total,'revision',q.revision,
      'sale_id',q.sale_id,'request',q.request,'updated_at',q.updated_at
    ),
    _proposed,auth.uid(),_idempotency_key
  ) RETURNING id INTO request_id;
  RETURN request_id;
END;
$fn$;

CREATE OR REPLACE FUNCTION public.execute_quotation_record_change(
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
  q public.quotations%ROWTYPE;
  prior_execution public.record_change_executions%ROWTYPE;
  execution_id uuid;
  next_revision integer;
  result_id uuid;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication is required' USING ERRCODE='42501'; END IF;
  IF _idempotency_key IS NULL OR char_length(_idempotency_key) NOT BETWEEN 8 AND 160 THEN
    RAISE EXCEPTION 'A valid execution idempotency key is required';
  END IF;
  SELECT * INTO req FROM public.record_change_requests WHERE id=_request_id FOR UPDATE;
  IF NOT FOUND OR req.scope_kind<>'business' OR req.operation<>'edit'
     OR req.branch_id IS NULL THEN RAISE EXCEPTION 'Quotation change request not found'; END IF;
  SELECT * INTO prior_execution FROM public.record_change_executions
  WHERE request_id=_request_id AND idempotency_key=_idempotency_key;
  IF FOUND THEN RETURN prior_execution.id; END IF;
  SELECT * INTO decision_row FROM public.record_change_decisions
  WHERE request_id=_request_id AND decision='approved'
  ORDER BY created_at DESC LIMIT 1;
  IF NOT FOUND OR decision_row.actor_id<>auth.uid() THEN
    RAISE EXCEPTION 'The approving authority must execute this approved quotation change' USING ERRCODE='42501';
  END IF;
  SELECT * INTO action_row FROM public.record_change_action_registry WHERE id=req.action_id;
  IF NOT FOUND OR NOT action_row.is_active OR action_row.handler_key<>'commerce.quotation.edit'
     OR action_row.domain_code<>'quotations' THEN
    RAISE EXCEPTION 'Quotation approval handler is not active' USING ERRCODE='42501';
  END IF;
  IF COALESCE(public.business_role_rank(req.business_id,auth.uid()),0)<80
     OR NOT public.has_permission(req.business_id,'sales.edit')
     OR NOT public.can_access_branch(req.business_id,req.branch_id) THEN
    RAISE EXCEPTION 'Current authority lacks quotation edit permission or branch access' USING ERRCODE='42501';
  END IF;
  SELECT * INTO q FROM public.quotations
  WHERE id=req.source_record_id AND business_id=req.business_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Quotation no longer exists'; END IF;
  IF q.revision::text<>req.source_version THEN
    INSERT INTO public.record_change_executions(
      request_id,decision_id,handler_key,outcome,source_version_before,
      failure_code,failure_detail,idempotency_key,executed_by
    ) VALUES (
      req.id,decision_row.id,action_row.handler_key,'stale',q.revision::text,
      'stale_source','The quotation changed after this request. Submit a new request.',_idempotency_key,auth.uid()
    ) RETURNING id INTO execution_id;
    RETURN execution_id;
  END IF;
  IF req.proposed_snapshot->>'id' IS DISTINCT FROM q.id::text
     OR req.proposed_snapshot->>'businessId' IS DISTINCT FROM q.business_id::text
     OR (req.proposed_snapshot->>'revision')::integer<>q.revision
     OR (req.proposed_snapshot->>'branchId')::uuid IS DISTINCT FROM q.branch_id THEN
    RAISE EXCEPTION 'Approved quotation snapshot no longer matches the source';
  END IF;

  INSERT INTO record_change_private.quotation_change_execution_context(
    backend_pid,transaction_id,quotation_id,operation,request_id,actor_id
  ) VALUES(pg_backend_pid(),txid_current(),q.id,'approved_edit',req.id,auth.uid());

  PERFORM public.save_quotation(req.proposed_snapshot);
  SELECT revision INTO next_revision FROM public.quotations WHERE id=q.id;
  DELETE FROM record_change_private.quotation_change_execution_context
  WHERE backend_pid=pg_backend_pid() AND transaction_id=txid_current()
    AND quotation_id=q.id AND request_id=req.id AND actor_id=auth.uid();

  INSERT INTO public.record_change_executions(
    request_id,decision_id,handler_key,outcome,source_version_before,
    source_version_after,result_record_id,idempotency_key,executed_by
  ) VALUES (
    req.id,decision_row.id,action_row.handler_key,'executed',q.revision::text,
    next_revision::text,q.id,_idempotency_key,auth.uid()
  ) RETURNING id INTO execution_id;
  RETURN execution_id;
END;
$fn$;

CREATE OR REPLACE FUNCTION public.list_quotation_record_change_requests(_business_id uuid)
RETURNS TABLE (
  request_id uuid,source_record_id uuid,operation text,reason text,
  source_snapshot jsonb,proposed_snapshot jsonb,requested_by uuid,requested_at timestamptz,
  decision text,decision_reason text,decided_by uuid,decided_at timestamptz,
  execution_id uuid,execution_outcome text,executed_at timestamptz
)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = ''
AS $fn$
DECLARE actor_rank smallint;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication is required' USING ERRCODE='42501'; END IF;
  actor_rank:=COALESCE(public.business_role_rank(_business_id,auth.uid()),0);
  IF actor_rank<=0 OR NOT public.has_permission(_business_id,'sales.view') THEN
    RAISE EXCEPTION 'Sales view permission is required' USING ERRCODE='42501';
  END IF;
  RETURN QUERY
  SELECT r.id,r.source_record_id,r.operation,r.reason,r.source_snapshot,r.proposed_snapshot,
    r.requested_by,r.created_at,COALESCE(d.decision,'pending'::text),d.decision_reason,
    d.actor_id,d.created_at,e.id,e.outcome,e.created_at
  FROM public.record_change_requests r
  JOIN public.record_change_action_registry a ON a.id=r.action_id
  LEFT JOIN LATERAL(SELECT x.decision,x.decision_reason,x.actor_id,x.created_at
    FROM public.record_change_decisions x WHERE x.request_id=r.id
    ORDER BY x.created_at DESC,x.id DESC LIMIT 1)d ON true
  LEFT JOIN LATERAL(SELECT x.id,x.outcome,x.created_at
    FROM public.record_change_executions x WHERE x.request_id=r.id
    ORDER BY x.created_at DESC,x.id DESC LIMIT 1)e ON true
  WHERE r.scope_kind='business' AND r.business_id=_business_id
    AND a.domain_code='quotations' AND a.action_code='quotation_edit'
    AND (r.requested_by=auth.uid() OR actor_rank>=50)
    AND public.can_access_branch(r.business_id,r.branch_id)
  ORDER BY r.created_at DESC,r.id DESC LIMIT 200;
END;
$fn$;

CREATE OR REPLACE FUNCTION public.convert_quotation(_business uuid,_id uuid,_period uuid,_date date)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=public
AS $fn$
DECLARE q public.quotations;i uuid:=gen_random_uuid();req jsonb;
BEGIN
  PERFORM pg_advisory_xact_lock(hashtextextended(_business::text,0));
  SELECT * INTO q FROM public.quotations WHERE id=_id AND business_id=_business FOR UPDATE;
  IF NOT FOUND OR NOT public.has_business_role(_business,'staff') OR NOT public.can_access_branch(_business,q.branch_id) THEN RAISE EXCEPTION 'Quotation access denied'; END IF;
  IF q.sale_id IS NOT NULL THEN RETURN q.sale_id; END IF;
  IF q.status='declined' OR (q.expires_on IS NOT NULL AND q.expires_on<_date) THEN RAISE EXCEPTION 'Quotation declined or expired'; END IF;
  IF public.normalize_member_mobile(q.customer->>'phone') IS NULL THEN RAISE EXCEPTION 'Valid customer mobile required before conversion'; END IF;
  INSERT INTO record_change_private.quotation_change_execution_context(
    backend_pid,transaction_id,quotation_id,operation,request_id,actor_id
  ) VALUES(pg_backend_pid(),txid_current(),q.id,'conversion',NULL,auth.uid());
  UPDATE public.quotations SET sale_id=i,status='converted',revision=revision+1,updated_at=now() WHERE id=q.id;
  DELETE FROM record_change_private.quotation_change_execution_context
  WHERE backend_pid=pg_backend_pid() AND transaction_id=txid_current()
    AND quotation_id=q.id AND operation='conversion' AND actor_id=auth.uid();
  req:=jsonb_build_object('id',i,'businessId',_business,'branchId',q.branch_id,'periodId',_period,'date',_date,'kind','sale','status','draft','sourceId',NULL,'partyId',q.party_id,'mobile',q.customer->>'phone','reference','INV-Q-'||q.id::text,'quotationId',q.id,'lines',q.lines,'payments','[]'::jsonb,'customerSnapshot',q.customer);
  PERFORM public.post_commerce_document(req);
  RETURN i;
END;
$fn$;

REVOKE ALL ON FUNCTION public.request_quotation_record_change(uuid,uuid,jsonb,text,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.request_quotation_record_change(uuid,uuid,jsonb,text,text) TO authenticated;
REVOKE ALL ON FUNCTION public.execute_quotation_record_change(uuid,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.execute_quotation_record_change(uuid,text) TO authenticated;
REVOKE ALL ON FUNCTION public.list_quotation_record_change_requests(uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.list_quotation_record_change_requests(uuid) TO authenticated;
REVOKE ALL ON FUNCTION public.convert_quotation(uuid,uuid,uuid,date) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.convert_quotation(uuid,uuid,uuid,date) TO authenticated;

COMMENT ON FUNCTION public.request_quotation_record_change(uuid,uuid,jsonb,text,text) IS
  'Captures immutable quotation before-state and proposed request; existing quotations are not directly editable.';
COMMENT ON FUNCTION public.execute_quotation_record_change(uuid,text) IS
  'Executes an independently approved quotation edit through the existing validated save_quotation domain function and a transaction-bound capability.';
