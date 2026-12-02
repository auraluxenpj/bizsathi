-- Isolated disposable PostgreSQL only. Synthetic rows are rolled back.
BEGIN;
DO $test$
DECLARE
  owner_id uuid := gen_random_uuid();
  admin_id uuid := gen_random_uuid();
  -- Migration 0099 deliberately limits business authority to the canonical Auraluxe workspace.
  business_id uuid := 'c0f0ed15-97e4-4859-ac8f-a2d4e81f5b01';
  action_id uuid := gen_random_uuid();
  denied_action_id uuid := gen_random_uuid();
  request_id uuid := gen_random_uuid();
  decision_id uuid;
  denied boolean;
  visible_count integer;
BEGIN
  INSERT INTO auth.users(id,email,email_confirmed_at,raw_user_meta_data,created_at,updated_at)
  VALUES
    (owner_id,'record-change-owner+'||owner_id||'@example.invalid',now(),'{}'::jsonb,now(),now()),
    (admin_id,'record-change-admin+'||admin_id||'@example.invalid',now(),'{}'::jsonb,now(),now());

  INSERT INTO public.businesses(id,name,created_by)
  VALUES (business_id,'Synthetic record-change approval test',owner_id);
  INSERT INTO public.business_memberships(business_id,user_id,role_code,status)
  VALUES (business_id,owner_id,'owner','active'),(business_id,admin_id,'admin','active');
  -- Match the repository's multi-role test fixtures: seed each business's
  -- legacy access-role mappings before relying on the authority-rank resolver.
  PERFORM public.seed_business_access_roles(business_id);
  ASSERT public.business_role_rank(business_id,admin_id)>=80,
    'Synthetic admin membership resolves to administrator authority';

  INSERT INTO public.record_change_action_registry(
    id,scope_kind,domain_code,action_code,operation,handler_key,payload_version,permission_key,is_active,created_by
  ) VALUES (
    action_id,'business','test_records','edit','edit','test_records.edit',1,'sales.view',true,owner_id
  );

  -- Authenticated clients cannot bypass typed adapters with direct table writes.
  ASSERT NOT has_table_privilege('authenticated','public.record_change_requests','INSERT'),
    'Authenticated users cannot insert requests directly';
  ASSERT NOT has_table_privilege('authenticated','public.record_change_requests','UPDATE'),
    'Authenticated users cannot update requests directly';
  ASSERT NOT has_table_privilege('authenticated','public.record_change_decisions','INSERT'),
    'Authenticated users cannot insert decisions directly';
  ASSERT NOT has_table_privilege('authenticated','public.record_change_executions','INSERT'),
    'Authenticated users cannot insert execution evidence directly';
  ASSERT has_function_privilege('authenticated','public.decide_record_change_request(uuid,text,text)','EXECUTE'),
    'Authenticated users can use the scoped decision RPC';
  ASSERT NOT has_function_privilege('anon','public.decide_record_change_request(uuid,text,text)','EXECUTE'),
    'Anonymous users cannot use the decision RPC';

  -- Seed a request as the isolated database owner while preserving the JWT actor
  -- observed by the same trigger used by future SECURITY DEFINER adapters.
  PERFORM set_config('request.jwt.claims',json_build_object('sub',admin_id,'role','authenticated')::text,true);

  ASSERT public.has_permission(business_id,'sales.view'),
    'Synthetic administrator has the permission required by the test action';
  INSERT INTO public.record_change_action_registry(
    id,scope_kind,domain_code,action_code,operation,handler_key,payload_version,permission_key,is_active,created_by
  ) VALUES (
    denied_action_id,'business','test_records','denied_edit','edit','test_records.denied_edit',1,'test.permission.not_granted',true,owner_id
  );
  denied := false;
  BEGIN
    INSERT INTO public.record_change_requests(
      scope_kind,business_id,action_id,source_record_id,source_version,
      operation,reason,source_snapshot,requested_by,idempotency_key
    ) VALUES (
      'business',business_id,denied_action_id,gen_random_uuid(),'v1',
      'edit','Attempt without the registered action permission','{}'::jsonb,admin_id,'test-denied-0001'
    );
  EXCEPTION WHEN insufficient_privilege THEN denied := true;
  END;
  ASSERT denied,'Request creation is rejected when the registered action permission is absent';
  INSERT INTO public.record_change_requests(
    id,scope_kind,business_id,action_id,source_record_id,source_version,
    operation,reason,source_snapshot,proposed_snapshot,requested_by,idempotency_key
  ) VALUES (
    request_id,'business',business_id,action_id,gen_random_uuid(),'v1',
    'edit','Correct an incorrectly entered party phone number',
    '{"phone":"111"}'::jsonb,'{"phone":"222"}'::jsonb,admin_id,'test-key-0001'
  );

  -- Requester cannot approve their own request.
  denied := false;
  BEGIN
    PERFORM public.decide_record_change_request(request_id,'approved','I approve my own request');
  EXCEPTION WHEN insufficient_privilege THEN denied := true;
  END;
  ASSERT denied,'Self-approval is rejected by the database guard';

  -- Higher-authority owner can decide; the immutable event records the actor.
  PERFORM set_config('request.jwt.claims',json_build_object('sub',owner_id,'role','authenticated')::text,true);
  decision_id := public.decide_record_change_request(request_id,'approved','Verified against source documents');
  ASSERT NOT public.can_read_record_change_request(request_id),
    'Evidence reads fail closed until a domain-specific snapshot permission resolver is registered';
  EXECUTE 'SET LOCAL ROLE authenticated';
  SELECT count(*) INTO visible_count FROM public.record_change_requests r WHERE r.id=request_id;
  EXECUTE 'RESET ROLE';
  ASSERT visible_count=0,
    'RLS does not disclose snapshots for a domain without a registered read resolver';

  denied := false;
  BEGIN
    PERFORM public.decide_record_change_request(request_id,'rejected','Conflicting second decision');
  EXCEPTION WHEN raise_exception OR unique_violation THEN denied := true;
  END;
  ASSERT denied,'Only one final decision can win, including concurrent attempts';

  INSERT INTO public.record_change_executions(
    request_id,decision_id,handler_key,outcome,source_version_before,source_version_after,
    idempotency_key,executed_by
  ) VALUES (request_id,decision_id,'test_records.edit','executed','v1','v2','test-exec-0001',owner_id);

  denied := false;
  BEGIN
    UPDATE public.record_change_requests SET reason='tampered' WHERE id=request_id;
  EXCEPTION WHEN insufficient_privilege THEN denied := true;
  END;
  ASSERT denied,'Request evidence cannot be overwritten';

  RAISE NOTICE 'UNIVERSAL_RECORD_CHANGE_FOUNDATION_TESTS_PASSED';
END;
$test$;
ROLLBACK;
