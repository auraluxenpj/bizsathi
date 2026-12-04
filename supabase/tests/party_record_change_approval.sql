-- Isolated disposable PostgreSQL only. All fixtures and approval evidence roll back.
BEGIN;
DO $test$
DECLARE
  owner_id uuid:=gen_random_uuid();
  requester_id uuid:=gen_random_uuid();
  reviewer_id uuid:=gen_random_uuid();
  v_business_id uuid:='c0f0ed15-97e4-4859-ac8f-a2d4e81f5b01';
  customer_id uuid:=gen_random_uuid();
  deactivation_customer_id uuid:=gen_random_uuid();
  edit_request_id uuid;
  edit_request_retry_id uuid;
  edit_decision_id uuid;
  edit_execution_id uuid;
  edit_execution_retry_id uuid;
  deactivate_request_id uuid;
  deactivate_decision_id uuid;
  deactivate_execution_id uuid;
  denied boolean;
BEGIN
  INSERT INTO auth.users(id,email,email_confirmed_at,raw_user_meta_data,created_at,updated_at)
  VALUES
    (owner_id,'record-change-owner+'||owner_id||'@example.invalid',now(),'{}',now(),now()),
    (requester_id,'party-change-requester+'||requester_id||'@example.invalid',now(),'{}',now(),now()),
    (reviewer_id,'party-change-reviewer+'||reviewer_id||'@example.invalid',now(),'{}',now(),now());

  INSERT INTO public.businesses(id,name,created_by)
  VALUES(v_business_id,'Party Approval Test',owner_id);
  INSERT INTO public.business_settings(business_id) VALUES(v_business_id);
  PERFORM public.seed_business_access_roles(v_business_id);
  INSERT INTO public.business_memberships(business_id,user_id,role_code,status)
  VALUES
    (v_business_id,owner_id,'owner','active'),
    (v_business_id,requester_id,'admin','active'),
    (v_business_id,reviewer_id,'admin','active');
  INSERT INTO public.business_member_access_roles(business_id,user_id,role_id,assigned_by,is_default)
  SELECT v_business_id,u.user_id,r.id,owner_id,true
  FROM (VALUES (requester_id),(reviewer_id)) AS u(user_id)
  JOIN public.business_access_roles r ON r.business_id=v_business_id AND r.code='legacy_admin'
  ON CONFLICT (business_id,user_id,role_id) DO NOTHING;
  INSERT INTO public.business_access_role_permissions(business_id,role_id,permission)
  SELECT v_business_id,r.id,'staff.edit' FROM public.business_access_roles r
  WHERE r.business_id=v_business_id AND r.code='legacy_admin'
  ON CONFLICT DO NOTHING;

  PERFORM set_config('request.jwt.claims',json_build_object('sub',requester_id,'role','authenticated')::text,true);
  SET LOCAL ROLE authenticated;
  INSERT INTO public.parties(id,business_id,kind,name,phone,email,address,pan_vat_number,category)
  VALUES
    (customer_id,v_business_id,'customer','Original Customer','9800000000','','','','retail'),
    (deactivation_customer_id,v_business_id,'customer','Deactivate Customer','9811111111','','','','retail');

  -- Ordinary direct UPDATE is blocked; all existing-party changes require approved execution context.
  denied:=false;
  BEGIN
    UPDATE public.parties SET name='Direct edit must fail' WHERE id=customer_id;
  EXCEPTION WHEN insufficient_privilege THEN denied:=true;
  END;
  ASSERT denied,'Direct party updates are blocked outside the approved execution handler';

  edit_request_id:=public.request_party_record_change(
    v_business_id,customer_id,'edit',jsonb_build_object('name','Approved Customer','phone','9800000001'),
    'Correct customer contact details','party-edit-key-'||customer_id
  );
  edit_request_retry_id:=public.request_party_record_change(
    v_business_id,customer_id,'edit',jsonb_build_object('name','Approved Customer','phone','9800000001'),
    'Correct customer contact details','party-edit-key-'||customer_id
  );
  ASSERT edit_request_id=edit_request_retry_id,'Request idempotency returns the original request';

  denied:=false;
  BEGIN
    PERFORM public.decide_record_change_request(edit_request_id,'approved','Requester cannot approve');
  EXCEPTION WHEN insufficient_privilege THEN denied:=true;
  END;
  ASSERT denied,'Requester cannot approve their own party change';

  RESET ROLE;
  PERFORM set_config('request.jwt.claims',json_build_object('sub',reviewer_id,'role','authenticated')::text,true);
  SET LOCAL ROLE authenticated;
  edit_decision_id:=public.decide_record_change_request(edit_request_id,'approved','Independent reviewer approved');
  edit_execution_id:=public.execute_party_record_change(edit_request_id,'party-edit-exec-'||customer_id);
  edit_execution_retry_id:=public.execute_party_record_change(edit_request_id,'party-edit-exec-'||customer_id);
  ASSERT edit_execution_id=edit_execution_retry_id,'Execution idempotency returns the original execution evidence';
  ASSERT (SELECT name FROM public.parties WHERE id=customer_id)='Approved Customer','Approved party name is applied';
  ASSERT (SELECT phone FROM public.parties WHERE id=customer_id)='9800000001','Approved party phone is applied';
  ASSERT (SELECT count(*) FROM public.record_change_executions WHERE request_id=edit_request_id AND outcome='executed')=1,
    'Exactly one successful execution evidence row is recorded';

  -- The requester creates the deactivation request; the independent reviewer approves it.
  RESET ROLE;
  PERFORM set_config('request.jwt.claims',json_build_object('sub',requester_id,'role','authenticated')::text,true);
  SET LOCAL ROLE authenticated;
  deactivate_request_id:=public.request_party_record_change(
    v_business_id,deactivation_customer_id,'delete',NULL,
    'Customer record is no longer active','party-deactivate-key-'||deactivation_customer_id
  );
  RESET ROLE;
  PERFORM set_config('request.jwt.claims',json_build_object('sub',reviewer_id,'role','authenticated')::text,true);
  SET LOCAL ROLE authenticated;
  deactivate_decision_id:=public.decide_record_change_request(
    deactivate_request_id,'approved','Independent reviewer approved deactivation'
  );
  deactivate_execution_id:=public.execute_party_record_change(
    deactivate_request_id,'party-deactivate-exec-'||deactivation_customer_id
  );
  ASSERT deactivate_execution_id IS NOT NULL,'Approved deactivation records execution evidence';
  ASSERT (SELECT is_active FROM public.parties WHERE id=deactivation_customer_id)=false,
    'Approved deactivation marks the customer inactive without deleting its history';
  ASSERT EXISTS(SELECT 1 FROM public.parties WHERE id=deactivation_customer_id),
    'Deactivated customer record remains available for historical references';

  ASSERT (SELECT count(*) FROM public.list_party_record_change_requests(v_business_id))=2,
    'Party approval inbox returns the two authorized requests';

  denied:=false;
  BEGIN
    PERFORM public.request_party_record_change(
      gen_random_uuid(),customer_id,'edit',jsonb_build_object('name','Cross-business edit'),
      'Attempt cross-business request','party-cross-business-key-'||customer_id
    );
  EXCEPTION WHEN OTHERS THEN denied:=true;
  END;
  ASSERT denied,'A party cannot be changed through another business identifier';
END
$test$;
ROLLBACK;
\echo PARTY RECORD CHANGE APPROVAL TESTS PASSED
