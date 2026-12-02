-- 0161: approved Bill Gallery tombstones and durable storage cleanup queue.
ALTER TABLE public.business_bills
  ADD COLUMN IF NOT EXISTS deleted_at timestamptz,
  ADD COLUMN IF NOT EXISTS deleted_by uuid REFERENCES auth.users(id) ON DELETE RESTRICT;

ALTER TABLE record_change_private.bill_change_execution_context
  ADD COLUMN IF NOT EXISTS operation text NOT NULL DEFAULT 'edit'
  CHECK (operation IN ('edit','delete'));

CREATE TABLE IF NOT EXISTS public.bill_storage_cleanup_outbox (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id uuid NOT NULL REFERENCES public.businesses(id) ON DELETE RESTRICT,
  bill_id uuid NOT NULL REFERENCES public.business_bills(id) ON DELETE RESTRICT,
  storage_path text NOT NULL,
  state text NOT NULL DEFAULT 'pending' CHECK (state IN ('pending','processing','completed','failed')),
  attempts integer NOT NULL DEFAULT 0 CHECK (attempts >= 0),
  available_at timestamptz NOT NULL DEFAULT now(),
  lease_token uuid,
  lease_expires_at timestamptz,
  last_error text,
  created_at timestamptz NOT NULL DEFAULT now(),
  completed_at timestamptz,
  UNIQUE (bill_id)
);
ALTER TABLE public.bill_storage_cleanup_outbox ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.bill_storage_cleanup_outbox FROM PUBLIC,anon,authenticated,service_role;

CREATE INDEX IF NOT EXISTS bill_storage_cleanup_outbox_ready_idx
  ON public.bill_storage_cleanup_outbox(state,available_at,created_at)
  WHERE state IN ('pending','failed','processing');

CREATE OR REPLACE FUNCTION public.guard_business_bill_approved_change()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $fn$
DECLARE ctx record;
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
  SELECT * INTO ctx FROM record_change_private.bill_change_execution_context c
  WHERE c.backend_pid=pg_backend_pid()
    AND c.transaction_id=txid_current()
    AND c.bill_id=OLD.id
    AND c.actor_id=auth.uid();
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Bill metadata can only be changed through an approved request'
      USING ERRCODE='42501';
  END IF;
  IF ctx.operation='edit' AND (NEW.deleted_at IS DISTINCT FROM OLD.deleted_at OR NEW.deleted_by IS DISTINCT FROM OLD.deleted_by) THEN
    RAISE EXCEPTION 'Metadata edit cannot alter bill deletion state';
  END IF;
  IF ctx.operation='delete' AND (
    NEW.caption IS DISTINCT FROM OLD.caption OR NEW.bill_date IS DISTINCT FROM OLD.bill_date
    OR NEW.deleted_at IS NULL OR NEW.deleted_by IS DISTINCT FROM auth.uid()
    OR OLD.deleted_at IS NOT NULL
  ) THEN
    RAISE EXCEPTION 'Approved bill deletion can only set the tombstone once';
  END IF;
  RETURN NEW;
END;
$fn$;

INSERT INTO public.record_change_action_registry
  (scope_kind,domain_code,action_code,operation,handler_key,payload_version,permission_key,is_active)
VALUES
  ('business','workspace','bill_meta_delete','delete','workspace.bill.meta.delete',1,'features.business_cards',true)
ON CONFLICT (scope_kind,domain_code,action_code) DO UPDATE
SET handler_key=EXCLUDED.handler_key,payload_version=EXCLUDED.payload_version,
    permission_key=EXCLUDED.permission_key,is_active=true;

CREATE OR REPLACE FUNCTION public.request_bill_delete(
  _business_id uuid,_bill_id uuid,_reason text,_idempotency_key text
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $fn$
DECLARE b public.business_bills%ROWTYPE;
DECLARE a public.record_change_action_registry%ROWTYPE;
DECLARE prior public.record_change_requests%ROWTYPE;
DECLARE rid uuid;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication is required' USING ERRCODE='42501'; END IF;
  IF _reason IS NULL OR char_length(btrim(_reason)) NOT BETWEEN 3 AND 1000 THEN RAISE EXCEPTION 'A reason between 3 and 1000 characters is required'; END IF;
  IF _idempotency_key IS NULL OR char_length(_idempotency_key) NOT BETWEEN 8 AND 160 THEN RAISE EXCEPTION 'A valid idempotency key is required'; END IF;
  SELECT * INTO b FROM public.business_bills WHERE id=_bill_id AND business_id=_business_id FOR UPDATE;
  IF NOT FOUND OR b.deleted_at IS NOT NULL THEN RAISE EXCEPTION 'Active bill not found in this business'; END IF;
  IF NOT public.has_permission(_business_id,'features.business_cards')
     OR NOT public.has_business_role(_business_id,'staff')
     OR (b.created_by<>auth.uid() AND NOT public.has_business_role(_business_id,'admin')) THEN
    RAISE EXCEPTION 'Only an authorized uploader or administrator can request this bill deletion' USING ERRCODE='42501';
  END IF;
  SELECT * INTO a FROM public.record_change_action_registry
  WHERE scope_kind='business' AND domain_code='workspace'
    AND action_code='bill_meta_delete' AND operation='delete' AND is_active;
  IF NOT FOUND THEN RAISE EXCEPTION 'Bill deletion approval action is not active'; END IF;
  SELECT * INTO prior FROM public.record_change_requests
  WHERE scope_kind='business' AND business_id=_business_id
    AND requested_by=auth.uid() AND idempotency_key=_idempotency_key;
  IF FOUND THEN
    IF prior.source_record_id<>_bill_id OR prior.action_id<>a.id THEN
      RAISE EXCEPTION 'Idempotency key was already used for a different change';
    END IF;
    RETURN prior.id;
  END IF;
  INSERT INTO public.record_change_requests(
    scope_kind,business_id,action_id,source_record_id,source_version,
    operation,reason,source_snapshot,proposed_snapshot,requested_by,idempotency_key
  ) VALUES (
    'business',_business_id,a.id,_bill_id,b.updated_at::text,'delete',btrim(_reason),
    jsonb_build_object('id',b.id,'business_id',b.business_id,'storage_path',b.storage_path,
      'caption',b.caption,'bill_date',b.bill_date,'mime_type',b.mime_type,
      'size_bytes',b.size_bytes,'created_by',b.created_by,'created_at',b.created_at,
      'updated_at',b.updated_at),
    jsonb_build_object('deletion_requested',true),auth.uid(),_idempotency_key
  ) RETURNING id INTO rid;
  RETURN rid;
END;
$fn$;

CREATE OR REPLACE FUNCTION public.execute_bill_delete_change(_request_id uuid,_idempotency_key text)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $fn$
DECLARE r public.record_change_requests%ROWTYPE;
DECLARE a public.record_change_action_registry%ROWTYPE;
DECLARE d public.record_change_decisions%ROWTYPE;
DECLARE b public.business_bills%ROWTYPE;
DECLARE prior public.record_change_executions%ROWTYPE;
DECLARE xid uuid;
DECLARE new_version timestamptz;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication is required' USING ERRCODE='42501'; END IF;
  IF _idempotency_key IS NULL OR char_length(_idempotency_key) NOT BETWEEN 8 AND 160 THEN RAISE EXCEPTION 'A valid execution idempotency key is required'; END IF;
  SELECT * INTO r FROM public.record_change_requests WHERE id=_request_id FOR UPDATE;
  IF NOT FOUND OR r.scope_kind<>'business' OR r.operation<>'delete' THEN RAISE EXCEPTION 'Bill deletion request not found'; END IF;
  SELECT * INTO prior FROM public.record_change_executions WHERE request_id=_request_id AND idempotency_key=_idempotency_key;
  IF FOUND THEN RETURN prior.id; END IF;
  SELECT * INTO d FROM public.record_change_decisions WHERE request_id=_request_id AND decision='approved' ORDER BY created_at DESC LIMIT 1;
  IF NOT FOUND THEN RAISE EXCEPTION 'An approved decision is required before execution' USING ERRCODE='42501'; END IF;
  IF d.actor_id<>auth.uid() THEN RAISE EXCEPTION 'The approving authority must execute this bill deletion' USING ERRCODE='42501'; END IF;
  SELECT * INTO a FROM public.record_change_action_registry WHERE id=r.action_id;
  IF NOT FOUND OR NOT a.is_active OR a.handler_key<>'workspace.bill.meta.delete' THEN RAISE EXCEPTION 'Bill deletion handler is not active' USING ERRCODE='42501'; END IF;
  IF COALESCE(public.business_role_rank(r.business_id,auth.uid()),0)<80
     OR NOT public.has_permission(r.business_id,'features.business_cards') THEN
    RAISE EXCEPTION 'Current authority does not have permission to execute this deletion' USING ERRCODE='42501';
  END IF;
  SELECT * INTO b FROM public.business_bills WHERE id=r.source_record_id AND business_id=r.business_id FOR UPDATE;
  IF NOT FOUND OR b.deleted_at IS NOT NULL THEN RAISE EXCEPTION 'Bill is already deleted or missing'; END IF;
  IF b.updated_at::text<>r.source_version THEN
    INSERT INTO public.record_change_executions(request_id,decision_id,handler_key,outcome,source_version_before,
      failure_code,failure_detail,idempotency_key,executed_by)
    VALUES(r.id,d.id,a.handler_key,'stale',b.updated_at::text,'stale_source',
      'The bill changed after this request was submitted. Submit a new request.',_idempotency_key,auth.uid())
    RETURNING id INTO xid;
    RETURN xid;
  END IF;
  INSERT INTO record_change_private.bill_change_execution_context(
    backend_pid,transaction_id,bill_id,request_id,actor_id,operation
  ) VALUES(pg_backend_pid(),txid_current(),b.id,r.id,auth.uid(),'delete');
  UPDATE public.business_bills SET deleted_at=clock_timestamp(),deleted_by=auth.uid()
  WHERE id=b.id AND business_id=r.business_id RETURNING updated_at INTO new_version;
  DELETE FROM record_change_private.bill_change_execution_context
  WHERE backend_pid=pg_backend_pid() AND transaction_id=txid_current()
    AND bill_id=b.id AND request_id=r.id AND actor_id=auth.uid();
  INSERT INTO public.bill_storage_cleanup_outbox(business_id,bill_id,storage_path)
  VALUES(r.business_id,b.id,b.storage_path);
  INSERT INTO public.record_change_executions(request_id,decision_id,handler_key,outcome,
    source_version_before,source_version_after,result_record_id,idempotency_key,executed_by)
  VALUES(r.id,d.id,a.handler_key,'executed',b.updated_at::text,new_version::text,b.id,_idempotency_key,auth.uid())
  RETURNING id INTO xid;
  RETURN xid;
END;
$fn$;

CREATE OR REPLACE FUNCTION public.claim_bill_storage_cleanup(_lease uuid,_limit integer DEFAULT 20)
RETURNS TABLE(id uuid,storage_path text,attempts integer)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $fn$
BEGIN
  IF auth.role()<>'service_role' THEN RAISE EXCEPTION 'Service role required' USING ERRCODE='42501'; END IF;
  RETURN QUERY
  WITH picked AS (
    SELECT o.id FROM public.bill_storage_cleanup_outbox o
    WHERE (o.state IN ('pending','failed') AND o.available_at<=now())
       OR (o.state='processing' AND o.lease_expires_at<now())
    ORDER BY o.created_at,o.id
    FOR UPDATE SKIP LOCKED LIMIT LEAST(GREATEST(COALESCE(_limit,20),1),50)
  )
  UPDATE public.bill_storage_cleanup_outbox o
  SET state='processing',lease_token=_lease,lease_expires_at=now()+interval '5 minutes',
      attempts=o.attempts+1,last_error=NULL
  FROM picked WHERE o.id=picked.id
  RETURNING o.id,o.storage_path,o.attempts;
END;
$fn$;

CREATE OR REPLACE FUNCTION public.finish_bill_storage_cleanup(_id uuid,_lease uuid)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $fn$
BEGIN
  IF auth.role()<>'service_role' THEN RAISE EXCEPTION 'Service role required' USING ERRCODE='42501'; END IF;
  UPDATE public.bill_storage_cleanup_outbox
  SET state='completed',completed_at=now(),lease_token=NULL,lease_expires_at=NULL,last_error=NULL
  WHERE id=_id AND state='processing' AND lease_token=_lease;
  RETURN FOUND;
END;
$fn$;

CREATE OR REPLACE FUNCTION public.fail_bill_storage_cleanup(_id uuid,_lease uuid,_error text)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $fn$
BEGIN
  IF auth.role()<>'service_role' THEN RAISE EXCEPTION 'Service role required' USING ERRCODE='42501'; END IF;
  UPDATE public.bill_storage_cleanup_outbox
  SET state='failed',available_at=now()+make_interval(mins=>LEAST(1440,GREATEST(1,attempts*5))),
      lease_token=NULL,lease_expires_at=NULL,last_error=left(COALESCE(_error,'Storage cleanup failed'),1000)
  WHERE id=_id AND state='processing' AND lease_token=_lease;
  RETURN FOUND;
END;
$fn$;

DROP POLICY IF EXISTS bills_objects_read ON storage.objects;
CREATE POLICY bills_objects_read ON storage.objects FOR SELECT TO authenticated
USING (
  bucket_id='bills' AND public.is_business_member(public.bill_object_business(name))
  AND NOT EXISTS (SELECT 1 FROM public.business_bills b WHERE b.storage_path=storage.objects.name AND b.deleted_at IS NOT NULL)
);

REVOKE ALL ON FUNCTION public.request_bill_delete(uuid,uuid,text,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.request_bill_delete(uuid,uuid,text,text) TO authenticated;
REVOKE ALL ON FUNCTION public.execute_bill_delete_change(uuid,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.execute_bill_delete_change(uuid,text) TO authenticated;
REVOKE ALL ON FUNCTION public.claim_bill_storage_cleanup(uuid,integer) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.claim_bill_storage_cleanup(uuid,integer) TO service_role;
REVOKE ALL ON FUNCTION public.finish_bill_storage_cleanup(uuid,uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.finish_bill_storage_cleanup(uuid,uuid) TO service_role;
REVOKE ALL ON FUNCTION public.fail_bill_storage_cleanup(uuid,uuid,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.fail_bill_storage_cleanup(uuid,uuid,text) TO service_role;
REVOKE ALL ON FUNCTION public.guard_business_bill_approved_change() FROM PUBLIC,anon,authenticated;
