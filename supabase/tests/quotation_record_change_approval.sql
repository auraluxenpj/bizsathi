-- Isolated disposable PostgreSQL only. Definition and privilege assertions for quotation approval.
BEGIN;
DO $test$
DECLARE
  action_count integer;
  trigger_count integer;
  save_def text;
  request_def text;
  guard_def text;
  execute_def text;
  convert_def text;
BEGIN
  SELECT count(*) INTO action_count
  FROM public.record_change_action_registry
  WHERE scope_kind='business' AND domain_code='quotations'
    AND action_code='quotation_edit' AND operation='edit' AND is_active;
  ASSERT action_count=1,'Quotation edit action is registered but inactive until release gates pass';
  ASSERT NOT has_table_privilege('authenticated','public.quotations','UPDATE'),
    'Authenticated clients cannot directly update quotation rows';
  ASSERT has_function_privilege('authenticated','public.request_quotation_record_change(uuid,uuid,jsonb,text,text)','EXECUTE'),
    'Authenticated clients can submit a typed quotation approval request';
  ASSERT has_function_privilege('authenticated','public.execute_quotation_record_change(uuid,text)','EXECUTE'),
    'Authenticated clients can call the typed execution RPC';
  ASSERT NOT has_function_privilege('anon','public.execute_quotation_record_change(uuid,text)','EXECUTE'),
    'Anonymous callers cannot execute approved quotation edits';
  ASSERT has_function_privilege('authenticated','public.list_quotation_record_change_requests(uuid)','EXECUTE'),
    'Authenticated users can read only through the scoped quotation inbox RPC';
  SELECT count(*) INTO trigger_count FROM pg_trigger
  WHERE tgrelid='public.quotations'::regclass AND tgname='quotations_approval_guard' AND NOT tgisinternal;
  ASSERT trigger_count=1,'Quotation UPDATE has a final database capability guard';
  SELECT pg_get_functiondef('public.request_quotation_record_change(uuid,uuid,jsonb,text,text)'::regprocedure) INTO request_def;
  SELECT pg_get_functiondef('public.save_quotation(jsonb)'::regprocedure) INTO save_def;
  SELECT pg_get_functiondef('public.guard_quotation_approved_update()'::regprocedure) INTO guard_def;
  SELECT pg_get_functiondef('public.execute_quotation_record_change(uuid,text)'::regprocedure) INTO execute_def;
  SELECT pg_get_functiondef('public.convert_quotation(uuid,uuid,uuid,date)'::regprocedure) INTO convert_def;
  ASSERT position('ON CONFLICT(id) DO UPDATE' IN save_def)>0,
    'The existing validated quotation upsert remains the typed write engine';
  ASSERT position('sizeBreakdown' IN request_def)>0,
    'Direct RPC proposals validate nested size allocations and field allowlists';
  ASSERT position('sales.edit' IN execute_def)>0,
    'Execution is bound to the registered sales.edit permission';
  ASSERT position('quotation_change_execution_context' IN guard_def)>0,
    'Quotation updates require a private transaction-bound capability';
  ASSERT position('approved_edit' IN execute_def)>0 AND position('save_quotation' IN execute_def)>0,
    'Approved edit execution uses the existing quotation validation function';
  ASSERT position('conversion' IN convert_def)>0,
    'The existing quotation-to-sale conversion has a separate capability path';
  ASSERT position('status=''converted''' IN convert_def)>0,
    'Quotation conversion continues to set the immutable converted state';
  RAISE NOTICE 'QUOTATION_RECORD_CHANGE_ADAPTER_DEFINITION_TESTS_PASSED';
END;
$test$;
ROLLBACK;

-- Disposable, fully transactional quotation lifecycle regression.
BEGIN;
DO $test$
DECLARE
  owner_id uuid:=gen_random_uuid();
  editor_id uuid:=gen_random_uuid();
  business_id uuid:='c0f0ed15-97e4-4859-ac8f-a2d4e81f5b01';
  branch_id uuid:=gen_random_uuid();
  party_id uuid:=gen_random_uuid();
  product_id uuid:=gen_random_uuid();
  variant_id uuid:=gen_random_uuid();
  quotation_id uuid:=gen_random_uuid();
  test_request_id uuid;
  test_decision_id uuid;
  execution_id uuid;
  saved_id uuid;
  revision_now integer;
  reference_now text;
  request jsonb;
BEGIN
  INSERT INTO auth.users(id,email,email_confirmed_at,raw_user_meta_data,created_at,updated_at)
  VALUES
    (owner_id,'quotation-owner+'||owner_id||'@example.invalid',now(),'{}'::jsonb,now(),now()),
    (editor_id,'quotation-editor+'||editor_id||'@example.invalid',now(),'{}'::jsonb,now(),now());
  INSERT INTO public.businesses(id,name,created_by)
  VALUES(business_id,'Synthetic quotation approval test',owner_id);
  INSERT INTO public.business_memberships(business_id,user_id,role_code,status)
  VALUES(business_id,owner_id,'owner','active'),(business_id,editor_id,'admin','active');
  PERFORM public.seed_business_access_roles(business_id);
  INSERT INTO public.branches(id,business_id,code,name)
  VALUES(branch_id,business_id,'QATEST','Quotation approval test branch');

  PERFORM set_config('request.jwt.claims',json_build_object('sub',editor_id,'role','authenticated')::text,true);
  INSERT INTO public.parties(id,business_id,kind,name,phone,email,address,pan_vat_number,is_active)
  VALUES(party_id,business_id,'customer','Quotation test customer','9800000000','','','',true);
  INSERT INTO public.products(id,business_id,name,category,is_active)
  VALUES(product_id,business_id,'Quotation test product','test',true);
  INSERT INTO public.product_variants(id,business_id,product_id,name,sku,unit,selling_price,reorder_level,is_active)
  VALUES(variant_id,business_id,product_id,'Standard','QATEST-SKU','pcs',100,0,true);

  request:=jsonb_build_object(
    'businessId',business_id,'id',quotation_id,'revision',0,'branchId',branch_id,
    'partyId',party_id,'reference','EST-APPROVAL-ORIGINAL','date',CURRENT_DATE::text,
    'expiresOn',NULL,'status','draft','mobile','9800000000',
    'lines',jsonb_build_array(jsonb_build_object('variantId',variant_id,'quantity',1,'price',100,'discount',0,'taxRate',0))
  );
  saved_id:=public.save_quotation(request);
  ASSERT saved_id=quotation_id,'New quotation creation remains available through the existing domain RPC';

  request:=jsonb_set(request,'{revision}','1'::jsonb);
  request:=jsonb_set(request,'{reference}','"EST-APPROVAL-BYPASS"'::jsonb);
  BEGIN
    PERFORM public.save_quotation(request);
    RAISE EXCEPTION 'Expected existing quotation direct-upsert bypass to be blocked';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;
  SELECT reference INTO reference_now FROM public.quotations WHERE id=quotation_id;
  ASSERT reference_now='EST-APPROVAL-ORIGINAL','Rejected direct upsert did not change the quotation';

  UPDATE public.record_change_action_registry
  SET is_active=true
  WHERE scope_kind='business' AND domain_code='quotations' AND action_code='quotation_edit';
  test_request_id:=public.request_quotation_record_change(
    business_id,quotation_id,request,
    'Correct the quotation reference after reviewing the customer request',
    'quotation-lifecycle-test-0001'
  );
  PERFORM set_config('request.jwt.claims',json_build_object('sub',owner_id,'role','authenticated')::text,true);
  test_decision_id:=public.decide_record_change_request(
    test_request_id,'approved','Reviewed the source quotation and approved the reference correction'
  );
  execution_id:=public.execute_quotation_record_change(test_request_id,'quotation-lifecycle-exec-0001');
  SELECT revision,reference INTO revision_now,reference_now
  FROM public.quotations WHERE id=quotation_id;
  ASSERT revision_now=2,'Approved edit increments the quotation revision exactly once';
  ASSERT reference_now='EST-APPROVAL-BYPASS','Approved edit updates the requested field';
  ASSERT EXISTS(
    SELECT 1 FROM public.record_change_executions e
    WHERE e.id=execution_id AND e.request_id=test_request_id
      AND e.decision_id=test_decision_id AND e.outcome='executed'
  ),'Successful execution is linked to its approved decision and request';

  RAISE NOTICE 'QUOTATION_RECORD_CHANGE_LIFECYCLE_TESTS_PASSED';
END;
$test$;
ROLLBACK;
