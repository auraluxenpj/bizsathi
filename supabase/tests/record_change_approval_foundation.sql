-- Isolated disposable PostgreSQL only. All fixtures and decisions roll back.
BEGIN;
DO $test$
DECLARE
  owner_id uuid:=gen_random_uuid();
  requester_id uuid:=gen_random_uuid();
  reviewer_id uuid:=gen_random_uuid();
  v_business_id uuid:='c0f0ed15-97e4-4859-ac8f-a2d4e81f5b01';
  request_id uuid:=gen_random_uuid();
  decision_id uuid;
  denied boolean;
BEGIN
  INSERT INTO auth.users(id,email,email_confirmed_at,raw_user_meta_data,created_at,updated_at)
  VALUES
    (owner_id,'record-change-owner+'||owner_id||'@example.invalid',now(),'{}',now(),now()),
    (requester_id,'record-change-requester+'||requester_id||'@example.invalid',now(),'{}',now(),now()),
    (reviewer_id,'record-change-reviewer+'||reviewer_id||'@example.invalid',now(),'{}',now(),now());

  INSERT INTO public.businesses(id,name,created_by)
  VALUES(v_business_id,'Record Change Approval Test',owner_id);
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

  INSERT INTO public.record_change_action_registry
    (scope_kind,domain_code,action_code,operation,handler_key,payload_version,permission_key,is_active)
  VALUES
    ('business','test','test_edit','edit','test.record.edit',1,'customers.edit',true);

  PERFORM set_config('request.jwt.claims',json_build_object('sub',requester_id,'role','authenticated')::text,true);
  INSERT INTO public.record_change_requests(
    id,scope_kind,business_id,action_id,source_record_id,source_version,
    operation,reason,source_snapshot,proposed_snapshot,requested_by,idempotency_key
  )
  SELECT request_id,'business',v_business_id,a.id,gen_random_uuid(),'v1',
    'edit','Test request reason',jsonb_build_object('value','before'),
    jsonb_build_object('value','after'),requester_id,'request-key-'||request_id
  FROM public.record_change_action_registry a
  WHERE a.scope_kind='business' AND a.domain_code='test' AND a.action_code='test_edit';

  -- Domain-specific snapshot resolvers are mandatory: unknown domains fail closed.
  ASSERT NOT public.can_read_record_change_request(request_id),
    'Unknown record domains must not expose snapshots or approval evidence';

  SET LOCAL ROLE authenticated;
  denied:=false;
  BEGIN
    PERFORM public.decide_record_change_request(request_id,'approved','Requester cannot approve');
  EXCEPTION WHEN insufficient_privilege THEN denied:=true;
  END;
  ASSERT denied,'Requester cannot approve their own request';

  RESET ROLE;
  PERFORM set_config('request.jwt.claims',json_build_object('sub',reviewer_id,'role','authenticated')::text,true);
  SET LOCAL ROLE authenticated;
  decision_id:=public.decide_record_change_request(request_id,'approved','Independent authority approved');
  ASSERT decision_id IS NOT NULL,'Independent authorized reviewer can approve';

  denied:=false;
  BEGIN
    PERFORM public.decide_record_change_request(request_id,'rejected','Second final decision');
  EXCEPTION WHEN unique_violation THEN denied:=true;
  END;
  ASSERT denied,'A request can have only one final decision';

  RESET ROLE;
  denied:=false;
  BEGIN
    UPDATE public.record_change_requests SET reason='tampered reason' WHERE id=request_id;
  EXCEPTION WHEN insufficient_privilege THEN denied:=true;
  END;
  ASSERT denied,'Request evidence cannot be updated';

  denied:=false;
  BEGIN
    DELETE FROM public.record_change_decisions WHERE id=decision_id;
  EXCEPTION WHEN insufficient_privilege THEN denied:=true;
  END;
  ASSERT denied,'Decision evidence cannot be deleted';

  ASSERT NOT has_table_privilege('authenticated','public.record_change_action_registry','SELECT'),
    'Action registry is not directly readable by authenticated clients';
  ASSERT NOT has_table_privilege('authenticated','public.record_change_requests','INSERT'),
    'Requests are inserted only through trusted domain adapters';
  ASSERT NOT has_table_privilege('authenticated','public.record_change_executions','INSERT'),
    'Executions are inserted only through trusted domain handlers';
END
$test$;
ROLLBACK;
\echo RECORD CHANGE APPROVAL FOUNDATION TESTS PASSED
