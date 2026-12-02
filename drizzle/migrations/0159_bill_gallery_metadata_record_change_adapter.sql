-- 0159: route Bill Gallery metadata edits through the universal approval ledger.
-- Direct metadata deletion is disabled until the approved tombstone + cleanup outbox
-- adapter is deployed. Storage deletion is allowed only for unregistered orphan uploads.

ALTER TABLE public.business_bills
  ADD COLUMN IF NOT EXISTS updated_at timestamptz NOT NULL DEFAULT now();

CREATE OR REPLACE FUNCTION public.touch_business_bill_updated_at()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $fn$
BEGIN
  NEW.updated_at := clock_timestamp();
  RETURN NEW;
END;
$fn$;

DROP TRIGGER IF EXISTS business_bills_touch_updated_at ON public.business_bills;
CREATE TRIGGER business_bills_touch_updated_at
  BEFORE UPDATE ON public.business_bills
  FOR EACH ROW EXECUTE FUNCTION public.touch_business_bill_updated_at();

CREATE SCHEMA IF NOT EXISTS record_change_private;
REVOKE ALL ON SCHEMA record_change_private FROM PUBLIC,anon,authenticated,service_role;

CREATE TABLE IF NOT EXISTS record_change_private.bill_change_execution_context (
  backend_pid integer NOT NULL,
  transaction_id bigint NOT NULL,
  bill_id uuid NOT NULL,
  request_id uuid NOT NULL,
  actor_id uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY (backend_pid,transaction_id,bill_id)
);
REVOKE ALL ON record_change_private.bill_change_execution_context FROM PUBLIC,anon,authenticated,service_role;

INSERT INTO public.record_change_action_registry
  (scope_kind,domain_code,action_code,operation,handler_key,payload_version,permission_key,is_active)
VALUES
  ('business','workspace','bill_meta_edit','edit','workspace.bill.meta.edit',1,'features.business_cards',true)
ON CONFLICT (scope_kind,domain_code,action_code) DO UPDATE
SET handler_key=EXCLUDED.handler_key,
    payload_version=EXCLUDED.payload_version,
    permission_key=EXCLUDED.permission_key,
    is_active=true;

CREATE OR REPLACE FUNCTION public.guard_business_bill_approved_change()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $fn$
BEGIN
  IF NEW.id IS DISTINCT FROM OLD.id
     OR NEW.business_id IS DISTINCT FROM OLD.business_id
     OR NEW.storage_path IS DISTINCT FROM OLD.storage_path
     OR NEW.mime_type IS DISTINCT FROM OLD.mime_type
     OR NEW.size_bytes IS DISTINCT FROM OLD.size_bytes
     OR NEW.created_by IS DISTINCT FROM OLD.created_by
     OR NEW.created_at IS DISTINCT FROM OLD.created_at THEN
    RAISE EXCEPTION 'Bill identity, tenant, file reference and upload history are immutable';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM record_change_private.bill_change_execution_context c
    WHERE c.backend_pid=pg_backend_pid()
      AND c.transaction_id=txid_current()
      AND c.bill_id=OLD.id
      AND c.actor_id=auth.uid()
  ) THEN
    RAISE EXCEPTION 'Bill metadata can only be changed through an approved request'
      USING ERRCODE='42501';
  END IF;
  RETURN NEW;
END;
$fn$;

DROP TRIGGER IF EXISTS business_bills_approval_guard ON public.business_bills;
CREATE TRIGGER business_bills_approval_guard
  BEFORE UPDATE ON public.business_bills
  FOR EACH ROW EXECUTE FUNCTION public.guard_business_bill_approved_change();
REVOKE UPDATE ON public.business_bills FROM PUBLIC,anon,authenticated;
DROP POLICY IF EXISTS bills_edit ON public.business_bills;

-- Prevent direct deletion of metadata. The next adapter will use a tombstone and
-- durable cleanup outbox instead of hard-deleting the metadata row.
REVOKE DELETE ON public.business_bills FROM PUBLIC,anon,authenticated;
DROP POLICY IF EXISTS bills_delete ON public.business_bills;

-- An uploader may still clean up an upload that failed before metadata registration.
-- Once an object is referenced by business_bills, authenticated storage DELETE is denied.
DROP POLICY IF EXISTS bills_objects_delete ON storage.objects;
CREATE POLICY bills_objects_delete ON storage.objects
  FOR DELETE TO authenticated
  USING (
    bucket_id='bills'
    AND NOT EXISTS (
      SELECT 1 FROM public.business_bills b WHERE b.storage_path=storage.objects.name
    )
    AND public.has_business_role(public.bill_object_business(name),'staff')
    AND (owner=auth.uid()
      OR public.has_business_role(public.bill_object_business(name),'admin'))
  );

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

CREATE OR REPLACE FUNCTION public.execute_bill_meta_change(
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
  bill_row public.business_bills%ROWTYPE;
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
    RAISE EXCEPTION 'Bill metadata change request not found';
  END IF;
  SELECT * INTO prior_execution FROM public.record_change_executions
  WHERE request_id=_request_id AND idempotency_key=_idempotency_key;
  IF FOUND THEN RETURN prior_execution.id; END IF;

  SELECT * INTO decision_row FROM public.record_change_decisions
  WHERE request_id=_request_id AND decision='approved'
  ORDER BY created_at DESC LIMIT 1;
  IF NOT FOUND THEN RAISE EXCEPTION 'An approved decision is required before execution' USING ERRCODE='42501'; END IF;
  IF decision_row.actor_id<>auth.uid() THEN
    RAISE EXCEPTION 'The approving authority must execute this bill change' USING ERRCODE='42501';
  END IF;

  SELECT * INTO action_row FROM public.record_change_action_registry WHERE id=req.action_id;
  IF NOT FOUND OR NOT action_row.is_active OR action_row.handler_key<>'workspace.bill.meta.edit' THEN
    RAISE EXCEPTION 'Bill metadata handler is not active' USING ERRCODE='42501';
  END IF;
  IF COALESCE(public.business_role_rank(req.business_id,auth.uid()),0)<80
     OR NOT public.has_permission(req.business_id,'features.business_cards') THEN
    RAISE EXCEPTION 'Current authority does not have permission to execute this change' USING ERRCODE='42501';
  END IF;

  SELECT * INTO bill_row FROM public.business_bills
  WHERE id=req.source_record_id AND business_id=req.business_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Bill no longer exists in this business'; END IF;

  IF bill_row.updated_at::text<>req.source_version THEN
    INSERT INTO public.record_change_executions(
      request_id,decision_id,handler_key,outcome,source_version_before,
      failure_code,failure_detail,idempotency_key,executed_by
    ) VALUES (
      req.id,decision_row.id,action_row.handler_key,'stale',bill_row.updated_at::text,
      'stale_source','The bill changed after this request was submitted. Submit a new request.',_idempotency_key,auth.uid()
    ) RETURNING id INTO execution_id;
    RETURN execution_id;
  END IF;

  INSERT INTO record_change_private.bill_change_execution_context(
    backend_pid,transaction_id,bill_id,request_id,actor_id
  ) VALUES(pg_backend_pid(),txid_current(),bill_row.id,req.id,auth.uid());

  UPDATE public.business_bills SET
    caption=CASE WHEN req.proposed_snapshot ? 'caption' THEN btrim(req.proposed_snapshot->>'caption') ELSE caption END,
    bill_date=CASE WHEN req.proposed_snapshot ? 'bill_date' THEN (req.proposed_snapshot->>'bill_date')::date ELSE bill_date END
  WHERE id=bill_row.id AND business_id=req.business_id
  RETURNING updated_at INTO next_version;

  DELETE FROM record_change_private.bill_change_execution_context
  WHERE backend_pid=pg_backend_pid() AND transaction_id=txid_current()
    AND bill_id=bill_row.id AND request_id=req.id AND actor_id=auth.uid();

  INSERT INTO public.record_change_executions(
    request_id,decision_id,handler_key,outcome,source_version_before,
    source_version_after,result_record_id,idempotency_key,executed_by
  ) VALUES (
    req.id,decision_row.id,action_row.handler_key,'executed',bill_row.updated_at::text,
    next_version::text,bill_row.id,_idempotency_key,auth.uid()
  ) RETURNING id INTO execution_id;
  RETURN execution_id;
END;
$fn$;

CREATE OR REPLACE FUNCTION public.list_bill_record_change_requests(_business_id uuid)
RETURNS TABLE (
  request_id uuid,
  source_record_id uuid,
  operation text,
  reason text,
  source_snapshot jsonb,
  proposed_snapshot jsonb,
  requested_by uuid,
  requested_at timestamptz,
  decision text,
  decision_reason text,
  decided_by uuid,
  decided_at timestamptz,
  execution_id uuid,
  execution_outcome text,
  executed_at timestamptz
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $fn$
DECLARE actor_rank smallint;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication is required' USING ERRCODE='42501'; END IF;
  actor_rank:=COALESCE(public.business_role_rank(_business_id,auth.uid()),0);
  IF actor_rank<=0 OR NOT public.has_permission(_business_id,'features.business_cards') THEN
    RAISE EXCEPTION 'Bill Gallery access is required' USING ERRCODE='42501';
  END IF;
  RETURN QUERY
  SELECT r.id,r.source_record_id,r.operation,r.reason,r.source_snapshot,r.proposed_snapshot,
    r.requested_by,r.created_at,COALESCE(d.decision,'pending'::text),
    d.decision_reason,d.actor_id,d.created_at,e.id,e.outcome,e.created_at
  FROM public.record_change_requests r
  JOIN public.record_change_action_registry a ON a.id=r.action_id
  JOIN public.business_bills b ON b.id=r.source_record_id AND b.business_id=r.business_id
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
    AND a.domain_code='workspace' AND a.action_code='bill_meta_edit'
    AND (r.requested_by=auth.uid() OR actor_rank>=50)
  ORDER BY r.created_at DESC,r.id DESC LIMIT 200;
END;
$fn$;

REVOKE ALL ON FUNCTION public.request_bill_meta_change(uuid,uuid,jsonb,text,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.request_bill_meta_change(uuid,uuid,jsonb,text,text) TO authenticated;
REVOKE ALL ON FUNCTION public.execute_bill_meta_change(uuid,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.execute_bill_meta_change(uuid,text) TO authenticated;
REVOKE ALL ON FUNCTION public.list_bill_record_change_requests(uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.list_bill_record_change_requests(uuid) TO authenticated;
REVOKE ALL ON FUNCTION public.guard_business_bill_approved_change() FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.touch_business_bill_updated_at() FROM PUBLIC,anon,authenticated;

COMMENT ON FUNCTION public.request_bill_meta_change(uuid,uuid,jsonb,text,text) IS
  'Creates a typed Bill Gallery metadata approval request. Only caption and bill date are mutable; file path and upload identity are immutable.';
COMMENT ON FUNCTION public.execute_bill_meta_change(uuid,text) IS
  'Executes an approved Bill Gallery metadata edit with stale-version validation, transaction-bound capability and append-only evidence.';
