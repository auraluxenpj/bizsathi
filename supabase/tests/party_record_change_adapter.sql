-- Isolated disposable PostgreSQL only. All fixtures and activation changes roll back.
-- This suite is included in the full ordered migration-replay SQL security workflow.
BEGIN;
DO $test$
DECLARE
  owner_id uuid := gen_random_uuid();
  admin_id uuid := gen_random_uuid();
  limited_id uuid := gen_random_uuid();
  platform_reviewer_id uuid := gen_random_uuid();
  limited_role_id uuid;
  business_id uuid := 'c0f0ed15-97e4-4859-ac8f-a2d4e81f5b01';
  party_id uuid := gen_random_uuid();
  stale_party_id uuid := gen_random_uuid();
  credit_party_id uuid := gen_random_uuid();
  v_request_id uuid;
  duplicate_request_id uuid;
  stale_request_id uuid;
  deactivation_guard_request_id uuid;
  v_decision_id uuid;
  v_stale_decision_id uuid;
  execution_id uuid;
  stale_execution_id uuid;
  opt_in_at timestamptz := now()-interval '2 days';
  actual_name text;
  actual_opt_in boolean;
  actual_opt_in_at timestamptz;
  stale_outcome text;
  inbox_count integer;
  decision_count integer;
  execution_count integer;
  party_action_count integer;
BEGIN
  INSERT INTO auth.users(id,email,email_confirmed_at,raw_user_meta_data,created_at,updated_at)
  VALUES
    (owner_id,'party-adapter-owner+'||owner_id||'@example.invalid',now(),'{}'::jsonb,now(),now()),
    (admin_id,'party-adapter-admin+'||admin_id||'@example.invalid',now(),'{}'::jsonb,now(),now()),
    (limited_id,'party-adapter-limited+'||limited_id||'@example.invalid',now(),'{}'::jsonb,now(),now()),
    (platform_reviewer_id,'party-adapter-platform-reviewer+'||platform_reviewer_id||'@example.invalid',now(),'{}'::jsonb,now(),now());
  INSERT INTO public.platform_owners(user_id,note) VALUES (platform_reviewer_id,'Synthetic independent reviewer fixture');
  INSERT INTO public.businesses(id,name,created_by)
  VALUES (business_id,'Synthetic party adapter test',owner_id);
  INSERT INTO public.business_memberships(business_id,user_id,role_code,status)
  VALUES (business_id,owner_id,'owner','active'),(business_id,admin_id,'admin','active'),(business_id,limited_id,'admin','active');
  PERFORM public.seed_business_access_roles(business_id);
  INSERT INTO public.business_access_roles(business_id,code,name,authority_rank,is_system,created_by)
  VALUES (business_id,'test_limited_admin','Test limited administrator',80,false,owner_id)
  RETURNING id INTO limited_role_id;
  INSERT INTO public.business_access_role_permissions(business_id,role_id,permission)
  SELECT business_id,limited_role_id,permission
  FROM public.business_permission_catalog
  WHERE permission<>'customers.view';
  DELETE FROM public.business_member_access_roles a
  WHERE a.business_id='c0f0ed15-97e4-4859-ac8f-a2d4e81f5b01'::uuid AND a.user_id=limited_id;
  INSERT INTO public.business_member_access_roles(business_id,user_id,role_id,assigned_by,is_default)
  VALUES (business_id,limited_id,limited_role_id,owner_id,true);

  UPDATE public.record_change_action_registry SET is_active=true
  WHERE scope_kind='business' AND domain_code='parties';
  SELECT count(*) INTO party_action_count FROM public.record_change_action_registry
  WHERE scope_kind='business' AND domain_code='parties' AND is_active;
  ASSERT party_action_count=5,'Exactly five reviewed typed party actions are available in the adapter test fixture';

  PERFORM set_config('request.jwt.claims',json_build_object('sub',admin_id,'role','authenticated')::text,true);
  ASSERT public.has_permission(business_id,'customers.edit'),'Admin has customer edit permission';
  ASSERT public.has_permission(business_id,'customers.delete'),'Admin has customer delete permission';
  ASSERT NOT has_table_privilege('authenticated','public.parties','UPDATE'),'Authenticated clients cannot directly update party rows';

  INSERT INTO public.parties(
    id,business_id,kind,name,phone,email,address,pan_vat_number,category,is_active,
    whatsapp_marketing_opt_in,whatsapp_opt_in_at
  ) VALUES (
    party_id,business_id,'customer','Before Name','9800000000','before@example.invalid',
    'Old address','PAN-1','Retail',true,true,opt_in_at
  );
  INSERT INTO public.parties(id,business_id,kind,name,phone,email,address,pan_vat_number,category,is_active)
  VALUES (stale_party_id,business_id,'customer','Stale Candidate','9800000001','','','','Retail',true);
  INSERT INTO public.parties(id,business_id,kind,name,phone,email,address,pan_vat_number,category,is_active)
  VALUES (credit_party_id,business_id,'customer','Credit Candidate','9800000002','','','','Retail',true);

  v_request_id := public.request_party_record_change(
    business_id,party_id,'edit',
    '{"name":"After Name","phone":"9811111111","address":"New address"}'::jsonb,
    'Correct contact details against verified customer information',
    'party-edit-test-0001'
  );
  SELECT count(*) INTO inbox_count FROM public.list_party_record_change_requests(business_id) q WHERE q.source_record_id=party_id AND q.decision='pending';
  ASSERT inbox_count=1,'Requester can read their own pending party request through the scoped inbox';
  PERFORM set_config('request.jwt.claims',json_build_object('sub',limited_id,'role','authenticated')::text,true);
  ASSERT public.business_role_rank(business_id,limited_id)>=80,'Limited administrator is within the approval reviewer authority tier';
  ASSERT public.has_permission(business_id,'customers.edit'),'Limited administrator retains customer edit permission';
  ASSERT NOT public.has_permission(business_id,'customers.view'),'Limited administrator lacks customer view permission';
  SELECT count(*) INTO inbox_count FROM public.list_party_record_change_requests(business_id) q WHERE q.source_record_id=party_id;
  ASSERT inbox_count=0,'Approval inbox does not disclose customer snapshots without customers.view permission';
  BEGIN
    PERFORM public.request_party_record_change(
      business_id,party_id,'edit','{"name":"Should Not Be Allowed"}'::jsonb,
      'Attempt request without customer view permission','party-hidden-test-0001'
    );
    RAISE EXCEPTION 'Expected missing customer view permission to reject the request';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;
  EXECUTE 'SET LOCAL ROLE authenticated';
  SELECT count(*) INTO inbox_count FROM public.record_change_requests WHERE id=v_request_id;
  EXECUTE 'RESET ROLE';
  ASSERT inbox_count=0,'Direct request-table SELECT does not expose contact snapshots without customers.view permission';
  PERFORM set_config('request.jwt.claims',json_build_object('sub',admin_id,'role','authenticated')::text,true);
  duplicate_request_id := public.request_party_record_change(
    business_id,party_id,'edit',
    '{"name":"After Name","phone":"9811111111","address":"New address"}'::jsonb,
    'Correct contact details against verified customer information',
    'party-edit-test-0001'
  );
  ASSERT duplicate_request_id=v_request_id,'Repeated request with the same idempotency key returns the original request';

  stale_request_id := public.request_party_record_change(
    business_id,stale_party_id,'edit',
    '{"name":"Proposed Name"}'::jsonb,
    'Correct the name after reviewing the customer record',
    'party-stale-test-0001'
  );
  -- Simulate a committed concurrent edit in this single-transaction regression harness.
  -- The normal touch trigger uses transaction_timestamp(), so disable it briefly for this fixture only.
  ALTER TABLE public.parties DISABLE TRIGGER parties_touch;
  ALTER TABLE public.parties DISABLE TRIGGER parties_approval_guard;
  UPDATE public.parties SET address='Changed after request',updated_at=updated_at+interval '1 second' WHERE id=stale_party_id;
  ALTER TABLE public.parties ENABLE TRIGGER parties_approval_guard;
  ALTER TABLE public.parties ENABLE TRIGGER parties_touch;

  PERFORM set_config('request.jwt.claims',json_build_object('sub',owner_id,'role','authenticated')::text,true);
  v_decision_id := public.decide_record_change_request(v_request_id,'approved','Verified the updated customer details');
  execution_id := public.execute_party_record_change(v_request_id,'party-exec-test-0001');
  v_stale_decision_id := public.decide_record_change_request(stale_request_id,'approved','Reviewed the proposed correction');
  stale_execution_id := public.execute_party_record_change(stale_request_id,'party-stale-exec-0001');

  SELECT name,whatsapp_marketing_opt_in,whatsapp_opt_in_at
  INTO actual_name,actual_opt_in,actual_opt_in_at
  FROM public.parties WHERE id=party_id;
  ASSERT actual_name='After Name','Approved edit updates the requested field';
  ASSERT actual_opt_in IS TRUE AND actual_opt_in_at=opt_in_at,'WhatsApp consent fields remain untouched';
  ASSERT EXISTS(
    SELECT 1 FROM public.record_change_executions e
    WHERE e.id=execution_id AND e.outcome='executed' AND e.decision_id=v_decision_id
  ),'Execution evidence links to the approved decision';
  PERFORM set_config('request.jwt.claims',json_build_object('sub',limited_id,'role','authenticated')::text,true);
  EXECUTE 'SET LOCAL ROLE authenticated';
  SELECT count(*) INTO inbox_count FROM public.record_change_requests WHERE id=v_request_id;
  SELECT count(*) INTO decision_count FROM public.record_change_decisions WHERE record_change_decisions.request_id=v_request_id;
  SELECT count(*) INTO execution_count FROM public.record_change_executions WHERE record_change_executions.request_id=v_request_id;
  EXECUTE 'RESET ROLE';
  ASSERT inbox_count=0 AND decision_count=0 AND execution_count=0,
    'Direct evidence-table SELECT does not expose party snapshots without the matching view permission';
  SELECT outcome INTO stale_outcome FROM public.record_change_executions WHERE id=stale_execution_id;
  ASSERT stale_outcome='stale','Changed source version is rejected and recorded as stale';
  ASSERT (SELECT name FROM public.parties WHERE id=stale_party_id)='Stale Candidate',
    'Stale request does not overwrite the intervening source edit';

  -- A delete-capable reviewer must also retain the edit permission required by
  -- the ordinary parties UPDATE trigger that performs soft deactivation.
  INSERT INTO public.business_access_role_permissions(business_id,role_id,permission)
  VALUES (business_id,limited_role_id,'customers.view')
  ON CONFLICT DO NOTHING;
  DELETE FROM public.business_access_role_permissions rp
  WHERE rp.business_id='c0f0ed15-97e4-4859-ac8f-a2d4e81f5b01'::uuid AND rp.role_id=limited_role_id AND rp.permission='customers.edit';
  PERFORM set_config('request.jwt.claims',json_build_object('sub',admin_id,'role','authenticated')::text,true);
  deactivation_guard_request_id := public.request_party_record_change(
    business_id,stale_party_id,'delete',NULL,
    'Deactivate a duplicate customer after checking the source record',
    'party-deactivate-guard-0001'
  );
  PERFORM set_config('request.jwt.claims',json_build_object('sub',limited_id,'role','authenticated')::text,true);
  ASSERT public.has_permission(business_id,'customers.delete'),'Limited reviewer retains customer delete permission';
  ASSERT NOT public.has_permission(business_id,'customers.edit'),'Limited reviewer lacks customer edit permission';
  BEGIN
    PERFORM public.decide_record_change_request(
      deactivation_guard_request_id,'approved','Attempt approval without the underlying edit permission'
    );
    RAISE EXCEPTION 'Expected missing customer edit permission to reject deactivation approval';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;
  ASSERT NOT EXISTS (
    SELECT 1 FROM public.record_change_decisions WHERE record_change_decisions.request_id=deactivation_guard_request_id
  ),'Deactivation cannot be approved by an actor lacking the edit permission required by the update trigger';

  PERFORM set_config('request.jwt.claims',json_build_object('sub',admin_id,'role','authenticated')::text,true);
  v_request_id := public.request_party_record_change(
    business_id,party_id,'delete',NULL,
    'Deactivate duplicate customer contact after confirming the surviving record',
    'party-deactivate-test-0001'
  );
  PERFORM set_config('request.jwt.claims',json_build_object('sub',owner_id,'role','authenticated')::text,true);
  v_decision_id := public.decide_record_change_request(v_request_id,'approved','Confirmed duplicate contact');
  execution_id := public.execute_party_record_change(v_request_id,'party-deactivate-exec-0001');
  ASSERT (SELECT is_active=false FROM public.parties WHERE id=party_id),
    'Approved delete performs soft deactivation rather than physical deletion';
  ASSERT EXISTS(
    SELECT 1 FROM public.record_change_executions e
    WHERE e.id=execution_id AND e.outcome='executed' AND e.decision_id=v_decision_id
  ),'Deactivation execution is recorded against its approval';

  PERFORM set_config('request.jwt.claims',json_build_object('sub',admin_id,'role','authenticated')::text,true);
  v_request_id := public.request_party_record_change(
    business_id,credit_party_id,'edit','{"credit_limit":5000.00}'::jsonb,
    'Set a verified credit limit for this customer account','party-credit-limit-test-0001'
  );
  PERFORM set_config('request.jwt.claims',json_build_object('sub',owner_id,'role','authenticated')::text,true);
  v_decision_id := public.decide_record_change_request(v_request_id,'approved','Credit terms checked against signed approval');
  execution_id := public.execute_party_record_change(v_request_id,'party-credit-limit-exec-0001');
  ASSERT (SELECT credit_limit=5000.00 FROM public.parties WHERE id=credit_party_id),
    'Approved credit-limit edit is executed through the same typed approval ledger';
  ASSERT EXISTS(SELECT 1 FROM public.record_change_executions e WHERE e.id=execution_id AND e.outcome='executed' AND e.decision_id=v_decision_id),
    'Credit-limit execution is linked to its approval';

  -- Production has a single business owner and independent platform owners.
  -- Verify an equal-rank platform owner can review and execute without becoming
  -- a business member or weakening the no-self-approval rule.
  PERFORM set_config('request.jwt.claims',json_build_object('sub',owner_id,'role','authenticated')::text,true);
  v_request_id := public.request_party_record_change(
    business_id,credit_party_id,'edit','{"phone":"platform-reviewed"}'::jsonb,
    'Correct customer contact after independent platform-owner review',
    'party-platform-reviewer-test-0001'
  );
  PERFORM set_config('request.jwt.claims',json_build_object('sub',platform_reviewer_id,'role','authenticated')::text,true);
  ASSERT public.business_role_rank(business_id,platform_reviewer_id)=100,
    'Independent platform owner receives the configured authority rank without business membership';
  ASSERT public.has_permission(business_id,'customers.edit'),
    'Independent platform owner passes the source action permission check';
  v_decision_id := public.decide_record_change_request(v_request_id,'approved','Independent review completed');
  execution_id := public.execute_party_record_change(v_request_id,'party-platform-review-exec-0001');
  ASSERT (SELECT phone='platform-reviewed' FROM public.parties WHERE id=credit_party_id),
    'Equal-rank independent platform owner can approve and execute an owner request';
  ASSERT EXISTS(SELECT 1 FROM public.record_change_executions e WHERE e.id=execution_id AND e.outcome='executed' AND e.decision_id=v_decision_id),
    'Platform-owner execution remains linked to the immutable approval event';

  RAISE NOTICE 'PARTY_RECORD_CHANGE_ADAPTER_TESTS_PASSED';
END;
$test$;
ROLLBACK;
