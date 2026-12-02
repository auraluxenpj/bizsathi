-- 0158: harden the direct-RPC quotation proposal payload and bind execution to the registered permission.
CREATE OR REPLACE FUNCTION public.request_quotation_record_change(
  _business_id uuid,_quotation_id uuid,_proposed jsonb,_reason text,_idempotency_key text
)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $fn$
DECLARE
  q public.quotations%ROWTYPE;
  action_row public.record_change_action_registry%ROWTYPE;
  existing_request public.record_change_requests%ROWTYPE;
  line_item jsonb;
  request_id uuid;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication is required' USING ERRCODE='42501'; END IF;
  IF _reason IS NULL OR char_length(btrim(_reason)) NOT BETWEEN 3 AND 1000 THEN RAISE EXCEPTION 'A reason between 3 and 1000 characters is required'; END IF;
  IF _idempotency_key IS NULL OR char_length(_idempotency_key) NOT BETWEEN 8 AND 160 THEN RAISE EXCEPTION 'A valid idempotency key is required'; END IF;
  IF _proposed IS NULL OR jsonb_typeof(_proposed)<>'object'
     OR EXISTS(SELECT 1 FROM jsonb_object_keys(_proposed) k
       WHERE k NOT IN ('businessId','id','revision','branchId','partyId','reference','date','expiresOn','status','mobile','lines'))
     OR (_proposed->>'id')::uuid IS DISTINCT FROM _quotation_id
     OR (_proposed->>'businessId')::uuid IS DISTINCT FROM _business_id THEN
    RAISE EXCEPTION 'Quotation request contains unsupported fields or changes its identity/business';
  END IF;
  IF jsonb_typeof(_proposed->'lines') IS DISTINCT FROM 'array'
     OR jsonb_array_length(_proposed->'lines') NOT BETWEEN 1 AND 100 THEN
    RAISE EXCEPTION 'Quotation must contain between 1 and 100 lines';
  END IF;
  FOR line_item IN SELECT value FROM jsonb_array_elements(_proposed->'lines') LOOP
    IF jsonb_typeof(line_item)<>'object'
       OR EXISTS(SELECT 1 FROM jsonb_object_keys(line_item) k
         WHERE k NOT IN ('variantId','quantity','price','discount','loyaltyDiscount','taxRate','sizeBreakdown')) THEN
      RAISE EXCEPTION 'Quotation line contains unsupported fields';
    END IF;
    IF line_item ? 'sizeBreakdown' THEN
      IF jsonb_typeof(line_item->'sizeBreakdown')<>'array'
         OR jsonb_array_length(line_item->'sizeBreakdown') NOT BETWEEN 1 AND 100
         OR EXISTS(
           SELECT 1 FROM jsonb_array_elements(line_item->'sizeBreakdown') sz
           WHERE jsonb_typeof(sz)<>'object'
             OR EXISTS(SELECT 1 FROM jsonb_object_keys(sz) k WHERE k NOT IN ('size','quantity'))
             OR jsonb_typeof(sz->'size')<>'string'
             OR char_length(btrim(sz->>'size')) NOT BETWEEN 1 AND 40
             OR jsonb_typeof(sz->'quantity')<>'number'
             OR (sz->>'quantity')::numeric<=0
             OR (sz->>'quantity')::numeric>999999
             OR (sz->>'quantity')::numeric<>round((sz->>'quantity')::numeric,3)
         ) THEN RAISE EXCEPTION 'Quotation size breakdown is invalid'; END IF;
      IF (SELECT count(*) FROM jsonb_array_elements(line_item->'sizeBreakdown')) <>
         (SELECT count(DISTINCT lower(sz->>'size')) FROM jsonb_array_elements(line_item->'sizeBreakdown') sz) THEN
        RAISE EXCEPTION 'Quotation size labels must be unique per line';
      END IF;
      IF (SELECT coalesce(sum((sz->>'quantity')::numeric),0) FROM jsonb_array_elements(line_item->'sizeBreakdown') sz)
         <> (line_item->>'quantity')::numeric THEN
        RAISE EXCEPTION 'Quotation size quantities must equal the line quantity';
      END IF;
    END IF;
    IF line_item ? 'loyaltyDiscount'
       AND ((line_item->>'loyaltyDiscount')::numeric<0
         OR (line_item->>'loyaltyDiscount')::numeric>(line_item->>'discount')::numeric) THEN
      RAISE EXCEPTION 'Quotation loyalty discount cannot exceed the line discount';
    END IF;
  END LOOP;
  IF NOT public.has_business_role(_business_id,'staff') OR NOT public.has_permission(_business_id,'sales.edit') THEN
    RAISE EXCEPTION 'Quotation edit permission is required' USING ERRCODE='42501';
  END IF;
  SELECT * INTO q FROM public.quotations WHERE id=_quotation_id AND business_id=_business_id FOR UPDATE;
  IF NOT FOUND OR NOT public.can_access_branch(_business_id,q.branch_id) THEN RAISE EXCEPTION 'Quotation not found or branch access denied' USING ERRCODE='42501'; END IF;
  IF q.status='converted' OR q.sale_id IS NOT NULL THEN RAISE EXCEPTION 'Converted quotations are locked'; END IF;
  IF q.revision<>coalesce((_proposed->>'revision')::integer,-1) THEN RAISE EXCEPTION 'Quotation changed; reload before requesting approval'; END IF;
  IF (_proposed->>'branchId')::uuid IS DISTINCT FROM q.branch_id THEN RAISE EXCEPTION 'Quotation branch cannot be changed through this action'; END IF;
  SELECT * INTO action_row FROM public.record_change_action_registry
  WHERE scope_kind='business' AND domain_code='quotations' AND action_code='quotation_edit' AND operation='edit' AND is_active;
  IF NOT FOUND THEN RAISE EXCEPTION 'Quotation approval action is not active'; END IF;
  SELECT * INTO existing_request FROM public.record_change_requests
  WHERE scope_kind='business' AND business_id=_business_id AND requested_by=auth.uid() AND idempotency_key=_idempotency_key;
  IF FOUND THEN
    IF existing_request.source_record_id<>_quotation_id OR existing_request.action_id<>action_row.id
       OR existing_request.proposed_snapshot IS DISTINCT FROM _proposed THEN
      RAISE EXCEPTION 'Idempotency key was already used for a different quotation change';
    END IF;
    RETURN existing_request.id;
  END IF;
  INSERT INTO public.record_change_requests(
    scope_kind,business_id,branch_id,action_id,source_record_id,source_version,
    operation,reason,source_snapshot,proposed_snapshot,requested_by,idempotency_key
  ) VALUES (
    'business',_business_id,q.branch_id,action_row.id,q.id,q.revision::text,'edit',btrim(_reason),
    jsonb_build_object('id',q.id,'business_id',q.business_id,'branch_id',q.branch_id,
      'party_id',q.party_id,'reference',q.reference,'quotation_date',q.quotation_date,
      'expires_on',q.expires_on,'status',q.status,'customer',q.customer,'lines',q.lines,
      'total',q.total,'revision',q.revision,'sale_id',q.sale_id,'request',q.request,'updated_at',q.updated_at),
    _proposed,auth.uid(),_idempotency_key
  ) RETURNING id INTO request_id;
  RETURN request_id;
END;
$fn$;

CREATE OR REPLACE FUNCTION public.execute_quotation_record_change(_request_id uuid,_idempotency_key text)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $fn$
DECLARE req public.record_change_requests%ROWTYPE; action_row public.record_change_action_registry%ROWTYPE;
decision_row public.record_change_decisions%ROWTYPE; q public.quotations%ROWTYPE;
prior_execution public.record_change_executions%ROWTYPE; execution_id uuid; next_revision integer;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication is required' USING ERRCODE='42501'; END IF;
  IF _idempotency_key IS NULL OR char_length(_idempotency_key) NOT BETWEEN 8 AND 160 THEN RAISE EXCEPTION 'A valid execution idempotency key is required'; END IF;
  SELECT * INTO req FROM public.record_change_requests WHERE id=_request_id FOR UPDATE;
  IF NOT FOUND OR req.scope_kind<>'business' OR req.operation<>'edit' OR req.branch_id IS NULL THEN RAISE EXCEPTION 'Quotation change request not found'; END IF;
  SELECT * INTO prior_execution FROM public.record_change_executions WHERE request_id=_request_id AND idempotency_key=_idempotency_key;
  IF FOUND THEN RETURN prior_execution.id; END IF;
  SELECT * INTO decision_row FROM public.record_change_decisions WHERE request_id=_request_id AND decision='approved' ORDER BY created_at DESC LIMIT 1;
  IF NOT FOUND OR decision_row.actor_id<>auth.uid() THEN RAISE EXCEPTION 'The approving authority must execute this approved quotation change' USING ERRCODE='42501'; END IF;
  SELECT * INTO action_row FROM public.record_change_action_registry WHERE id=req.action_id;
  IF NOT FOUND OR NOT action_row.is_active OR action_row.handler_key<>'commerce.quotation.edit'
     OR action_row.domain_code<>'quotations' OR action_row.permission_key<>'sales.edit' THEN
    RAISE EXCEPTION 'Quotation approval handler is not active or permission mapping changed' USING ERRCODE='42501';
  END IF;
  IF COALESCE(public.business_role_rank(req.business_id,auth.uid()),0)<80
     OR NOT public.has_permission(req.business_id,action_row.permission_key)
     OR NOT public.can_access_branch(req.business_id,req.branch_id) THEN
    RAISE EXCEPTION 'Current authority lacks quotation edit permission or branch access' USING ERRCODE='42501';
  END IF;
  SELECT * INTO q FROM public.quotations WHERE id=req.source_record_id AND business_id=req.business_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Quotation no longer exists'; END IF;
  IF q.revision::text<>req.source_version THEN
    INSERT INTO public.record_change_executions(request_id,decision_id,handler_key,outcome,source_version_before,
      failure_code,failure_detail,idempotency_key,executed_by)
    VALUES(req.id,decision_row.id,action_row.handler_key,'stale',q.revision::text,
      'stale_source','The quotation changed after this request. Submit a new request.',_idempotency_key,auth.uid())
    RETURNING id INTO execution_id;
    RETURN execution_id;
  END IF;
  IF req.proposed_snapshot->>'id' IS DISTINCT FROM q.id::text
     OR req.proposed_snapshot->>'businessId' IS DISTINCT FROM q.business_id::text
     OR (req.proposed_snapshot->>'revision')::integer<>q.revision
     OR (req.proposed_snapshot->>'branchId')::uuid IS DISTINCT FROM q.branch_id THEN
    RAISE EXCEPTION 'Approved quotation snapshot no longer matches the source';
  END IF;
  INSERT INTO record_change_private.quotation_change_execution_context(
    backend_pid,transaction_id,quotation_id,operation,request_id,actor_id)
  VALUES(pg_backend_pid(),txid_current(),q.id,'approved_edit',req.id,auth.uid());
  PERFORM public.save_quotation(req.proposed_snapshot);
  SELECT revision INTO next_revision FROM public.quotations WHERE id=q.id;
  DELETE FROM record_change_private.quotation_change_execution_context
  WHERE backend_pid=pg_backend_pid() AND transaction_id=txid_current()
    AND quotation_id=q.id AND request_id=req.id AND actor_id=auth.uid();
  INSERT INTO public.record_change_executions(request_id,decision_id,handler_key,outcome,source_version_before,
    source_version_after,result_record_id,idempotency_key,executed_by)
  VALUES(req.id,decision_row.id,action_row.handler_key,'executed',q.revision::text,next_revision::text,q.id,_idempotency_key,auth.uid())
  RETURNING id INTO execution_id;
  RETURN execution_id;
END;
$fn$;
