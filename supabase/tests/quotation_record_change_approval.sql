-- Isolated disposable PostgreSQL only. All quotation fixtures and approval evidence roll back.
BEGIN;
DO $test$
DECLARE
  owner_id uuid:=gen_random_uuid();
  requester_id uuid:=gen_random_uuid();
  reviewer_id uuid:=gen_random_uuid();
  v_business_id uuid:='c0f0ed15-97e4-4859-ac8f-a2d4e81f5b01';
  branch_id uuid;
  period_id uuid;
  party_id uuid;
  variant_id uuid;
  v_quotation_id uuid:=gen_random_uuid();
  initial_request jsonb;
  proposed_request jsonb;
  v_request_id uuid;
  request_retry_id uuid;
  decision_id uuid;
  execution_id uuid;
  execution_retry_id uuid;
  sale_id uuid;
  denied boolean;
BEGIN
  INSERT INTO auth.users(id,email,email_confirmed_at,raw_user_meta_data,created_at,updated_at)
  VALUES
    (owner_id,'quotation-approval-owner+'||owner_id||'@example.invalid',now(),'{}',now(),now()),
    (requester_id,'quotation-approval-requester+'||requester_id||'@example.invalid',now(),'{}',now(),now()),
    (reviewer_id,'quotation-approval-reviewer+'||reviewer_id||'@example.invalid',now(),'{}',now(),now());
  INSERT INTO public.profiles(id) VALUES(owner_id),(requester_id),(reviewer_id) ON CONFLICT DO NOTHING;

  INSERT INTO public.businesses(id,name,created_by)
  VALUES(v_business_id,'Quotation Approval Test',owner_id);
  INSERT INTO public.business_settings(business_id) VALUES(v_business_id);
  PERFORM public.seed_business_access_roles(v_business_id);
  INSERT INTO public.business_memberships(business_id,user_id,role_code,status)
  VALUES
    (v_business_id,owner_id,'owner','active'),
    (v_business_id,requester_id,'admin','active'),
    (v_business_id,reviewer_id,'admin','active');
  INSERT INTO public.business_member_access_roles(business_id,user_id,role_id,assigned_by,is_default)
  SELECT v_business_id,u.user_id,r.id,owner_id,true
  FROM (VALUES (owner_id,'legacy_owner'),(requester_id,'legacy_admin'),(reviewer_id,'legacy_admin')) AS u(user_id,role_code)
  JOIN public.business_access_roles r ON r.business_id=v_business_id AND r.code=u.role_code
  ON CONFLICT (business_id,user_id,role_id) DO NOTHING;
  INSERT INTO public.business_access_role_permissions(business_id,role_id,permission)
  SELECT v_business_id,r.id,'staff.edit' FROM public.business_access_roles r
  WHERE r.business_id=v_business_id AND r.code='legacy_admin'
  ON CONFLICT DO NOTHING;

  PERFORM set_config('request.jwt.claims',json_build_object('sub',owner_id,'role','authenticated')::text,true);
  SET LOCAL ROLE authenticated;
  INSERT INTO public.branches(business_id,code,name)
  VALUES(v_business_id,'QA','Quotation Approval Branch') RETURNING id INTO branch_id;
  INSERT INTO public.branch_memberships(business_id,branch_id,user_id,granted_by)
  VALUES
    (v_business_id,branch_id,owner_id,owner_id),
    (v_business_id,branch_id,requester_id,owner_id),
    (v_business_id,branch_id,reviewer_id,owner_id);
  INSERT INTO public.financial_periods(business_id,name,start_date,end_date)
  VALUES(v_business_id,'Open','2026-01-01','2026-12-31') RETURNING id INTO period_id;
  INSERT INTO public.parties(business_id,kind,name,phone,address)
  VALUES(v_business_id,'customer','Quotation Customer','9812345678','Test Address')
  RETURNING id INTO party_id;
  PERFORM public.save_catalogue_variant(v_business_id,
    '[{"product_name":"Approval Test Dress","sku":"QA-QUOTATION-01","selling_price":200}]');
  SELECT id INTO variant_id FROM public.product_variants
  WHERE business_id=v_business_id AND sku='QA-QUOTATION-01';
  ASSERT variant_id IS NOT NULL,'Quotation test variant is created';
  PERFORM public.post_stock_operation(v_business_id,gen_random_uuid(),variant_id,branch_id,NULL,'opening',10,'Opening','Quotation approval test stock');

  initial_request:=jsonb_build_object(
    'businessId',v_business_id,'id',v_quotation_id,'revision',0,'branchId',branch_id,
    'partyId',party_id,'date','2026-12-04','expiresOn',NULL,'reference','EST-QA-1',
    'status','accepted','mobile','9812345678',
    'lines',jsonb_build_array(jsonb_build_object(
      'variantId',variant_id,'quantity',2,'price',123.45,'discount',6.78,'taxRate',0
    ))
  );
  ASSERT public.save_quotation(initial_request)=v_quotation_id,'Initial quotation is created';
  ASSERT (SELECT revision FROM public.quotations WHERE id=v_quotation_id)=1,'Initial quotation revision is one';

  RESET ROLE;
  PERFORM set_config('request.jwt.claims',json_build_object('sub',requester_id,'role','authenticated')::text,true);
  SET LOCAL ROLE authenticated;
  proposed_request:=initial_request||jsonb_build_object('revision',1,'reference','EST-QA-1-APPROVED');
  v_request_id:=public.request_quotation_record_change(
    v_business_id,v_quotation_id,proposed_request,
    'Correct quotation reference after customer confirmation',
    'quotation-edit-key-'||v_quotation_id
  );
  request_retry_id:=public.request_quotation_record_change(
    v_business_id,v_quotation_id,proposed_request,
    'Correct quotation reference after customer confirmation',
    'quotation-edit-key-'||v_quotation_id
  );
  ASSERT v_request_id=request_retry_id,'Quotation request idempotency returns the original request';

  denied:=false;
  BEGIN
    PERFORM public.save_quotation(proposed_request);
  EXCEPTION WHEN insufficient_privilege THEN denied:=true;
  END;
  ASSERT denied,'Direct quotation edits are blocked without approved execution context';

  denied:=false;
  BEGIN
    PERFORM public.decide_record_change_request(v_request_id,'approved','Requester cannot approve');
  EXCEPTION WHEN insufficient_privilege THEN denied:=true;
  END;
  ASSERT denied,'Quotation requester cannot approve their own request';

  RESET ROLE;
  PERFORM set_config('request.jwt.claims',json_build_object('sub',reviewer_id,'role','authenticated')::text,true);
  SET LOCAL ROLE authenticated;
  decision_id:=public.decide_record_change_request(v_request_id,'approved','Independent authority approved quotation correction');
  execution_id:=public.execute_quotation_record_change(v_request_id,'quotation-edit-exec-'||v_quotation_id);
  execution_retry_id:=public.execute_quotation_record_change(v_request_id,'quotation-edit-exec-'||v_quotation_id);
  ASSERT execution_id=execution_retry_id,'Quotation execution is idempotent';
  ASSERT (SELECT reference FROM public.quotations WHERE id=v_quotation_id)='EST-QA-1-APPROVED',
    'Approved quotation reference is applied';
  ASSERT (SELECT revision FROM public.quotations WHERE id=v_quotation_id)=2,
    'Approved quotation edit advances revision exactly once';
  ASSERT (SELECT count(*) FROM public.record_change_executions WHERE request_id=v_request_id AND outcome='executed')=1,
    'Exactly one successful quotation execution is recorded';
  ASSERT (SELECT count(*) FROM public.list_quotation_record_change_requests(v_business_id))=1,
    'Quotation approval inbox returns the authorized request';

  -- The new edit guard must preserve the dedicated conversion capability.
  sale_id:=public.convert_quotation(v_business_id,v_quotation_id,period_id,'2026-12-04');
  ASSERT sale_id IS NOT NULL,'Approved quotation remains convertible';
  ASSERT (SELECT status FROM public.quotations WHERE id=v_quotation_id)='converted',
    'Quotation conversion marks the estimate converted';
  ASSERT (SELECT sale_id FROM public.quotations WHERE id=v_quotation_id)=sale_id,
    'Quotation conversion preserves the linked sale';
  ASSERT (SELECT count(*) FROM public.commerce_documents WHERE commerce_documents.quotation_id=v_quotation_id)=1,
    'Quotation conversion creates exactly one linked draft sale';
END
$test$;
ROLLBACK;
\echo QUOTATION RECORD CHANGE APPROVAL TESTS PASSED
