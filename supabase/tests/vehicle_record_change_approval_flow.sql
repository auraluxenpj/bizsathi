-- Isolated disposable PostgreSQL only. Exercises vehicle/driver approval end to end.
BEGIN;
DO $test$
DECLARE
  owner_id uuid:=gen_random_uuid();
  requester_id uuid:=gen_random_uuid();
  reviewer_id uuid:=gen_random_uuid();
  b uuid:='c0f0ed15-97e4-4859-ac8f-a2d4e81f5b01';
  br uuid;
  br_private uuid;
  vehicle_id uuid;
  driver_id uuid;
  request_id uuid;
  repeat_request_id uuid;
  stale_request_id uuid;
  stale_execution_id uuid;
  decision_id uuid;
  execution_id uuid;
  denied boolean;
BEGIN
  INSERT INTO auth.users(id,email,email_confirmed_at,raw_user_meta_data,created_at,updated_at)
  VALUES
    (owner_id,'vehicle-approval-owner+'||owner_id||'@example.invalid',now(),'{}',now(),now()),
    (requester_id,'vehicle-approval-requester+'||requester_id||'@example.invalid',now(),'{}',now(),now()),
    (reviewer_id,'vehicle-approval-reviewer+'||reviewer_id||'@example.invalid',now(),'{}',now(),now());

  INSERT INTO public.businesses(id,name,created_by)
  VALUES(b,'Vehicle Record Change Approval Test',owner_id);
  INSERT INTO public.business_settings(business_id) VALUES(b);
  PERFORM public.seed_business_access_roles(b);
  INSERT INTO public.business_memberships(business_id,user_id,role_code,status)
  VALUES
    (b,owner_id,'admin','active'),
    (b,requester_id,'staff','active'),
    (b,reviewer_id,'admin','active');
  INSERT INTO public.business_member_access_roles(business_id,user_id,role_id,assigned_by,is_default)
  SELECT b,u.user_id,r.id,owner_id,true
  FROM (VALUES(owner_id,'legacy_admin'),(requester_id,'legacy_staff'),(reviewer_id,'legacy_admin')) AS u(user_id,role_code)
  JOIN public.business_access_roles r ON r.business_id=b AND r.code=u.role_code
  ON CONFLICT (business_id,user_id,role_id) DO NOTHING;
  INSERT INTO public.business_access_role_permissions(business_id,role_id,permission)
  SELECT b,r.id,p.permission
  FROM public.business_access_roles r
  CROSS JOIN (VALUES('expenses.view'),('expenses.create'),('expenses.edit')) AS p(permission)
  WHERE r.business_id=b AND r.code IN ('legacy_admin','legacy_staff')
  ON CONFLICT DO NOTHING;

  PERFORM set_config('request.jwt.claims',json_build_object('sub',owner_id,'role','authenticated')::text,true);
  INSERT INTO public.branches(business_id,code,name) VALUES(b,'MAIN','Main') RETURNING id INTO br;
  INSERT INTO public.branches(business_id,code,name) VALUES(b,'PRIVATE','Private') RETURNING id INTO br_private;
  INSERT INTO public.branch_memberships(business_id,branch_id,user_id,granted_by)
  VALUES
    (b,br,owner_id,owner_id),(b,br,requester_id,owner_id),(b,br,reviewer_id,owner_id),
    (b,br_private,owner_id,owner_id);

  SET LOCAL ROLE authenticated;
  INSERT INTO public.vehicle_records(business_id,branch_id,registration_number,make_model,created_by)
  VALUES(b,br,'BA 2 PA 8888','Initial Model',owner_id) RETURNING id INTO vehicle_id;
  INSERT INTO public.vehicle_drivers(business_id,full_name,phone,licence_number,created_by)
  VALUES(b,'Initial Driver','9800000000','LIC-001',owner_id) RETURNING id INTO driver_id;
  INSERT INTO public.vehicle_records(business_id,branch_id,registration_number,make_model,created_by)
  VALUES(b,br_private,'BA 2 PA 7777','Private Branch Vehicle',owner_id);

  -- A staff/admin requester can submit a branch-scoped edit with an immutable snapshot.
  PERFORM set_config('request.jwt.claims',json_build_object('sub',requester_id,'role','authenticated')::text,true);
  request_id:=public.request_vehicle_record_change(
    b,'vehicle',vehicle_id,'edit',
    jsonb_build_object('make_model','Updated Model'),
    'Correct the vehicle model in the register','vehicle-edit-key-0001'
  );
  repeat_request_id:=public.request_vehicle_record_change(
    b,'vehicle',vehicle_id,'edit',
    jsonb_build_object('make_model','Updated Model'),
    'Correct the vehicle model in the register','vehicle-edit-key-0001'
  );
  ASSERT request_id=repeat_request_id,'Repeated request with same idempotency key returns the original request';
  ASSERT public.can_read_record_change_request(request_id),'Requester can read their own request snapshot';
  ASSERT (SELECT source_snapshot->>'make_model' FROM public.record_change_requests WHERE id=request_id)='Initial Model',
    'Request preserves the before snapshot';
  ASSERT (SELECT proposed_snapshot->>'make_model' FROM public.record_change_requests WHERE id=request_id)='Updated Model',
    'Request preserves the proposed snapshot';

  denied:=false;
  BEGIN
    PERFORM public.decide_record_change_request(request_id,'approved','Self approval attempt');
  EXCEPTION WHEN insufficient_privilege THEN denied:=true;
  END;
  ASSERT denied,'Requester cannot approve their own request';

  -- A different authority reviews and executes the approved change.
  PERFORM set_config('request.jwt.claims',json_build_object('sub',reviewer_id,'role','authenticated')::text,true);
  decision_id:=public.decide_record_change_request(request_id,'approved','Verified vehicle registration evidence');
  ASSERT decision_id IS NOT NULL,'Independent authority can approve';
  ASSERT public.can_read_record_change_request(request_id),'Branch-authorized reviewer can read the request';
  execution_id:=public.execute_vehicle_record_change(request_id,'vehicle-exec-key-0001');
  ASSERT (SELECT outcome FROM public.record_change_executions WHERE id=execution_id)='executed',
    'Approved vehicle edit executes and records immutable evidence';
  ASSERT (SELECT make_model FROM public.vehicle_records WHERE id=vehicle_id)='Updated Model',
    'Approved vehicle edit changes only the intended field';
  ASSERT public.execute_vehicle_record_change(request_id,'vehicle-exec-key-0001')=execution_id,
    'Vehicle change execution is idempotent';

  -- A source changed after request submission is recorded stale, never overwritten.
  PERFORM set_config('request.jwt.claims',json_build_object('sub',requester_id,'role','authenticated')::text,true);
  stale_request_id:=public.request_vehicle_record_change(
    b,'vehicle',vehicle_id,'edit',jsonb_build_object('make_model','Stale Model'),
    'Attempt to update a model after a concurrent odometer update','vehicle-edit-key-0002'
  );
  PERFORM set_config('request.jwt.claims',json_build_object('sub',owner_id,'role','authenticated')::text,true);
  INSERT INTO public.vehicle_activity_logs(business_id,vehicle_id,activity_type,activity_date,odometer,amount,created_by)
  VALUES(b,vehicle_id,'trip',current_date,45,0,owner_id);
  PERFORM set_config('request.jwt.claims',json_build_object('sub',reviewer_id,'role','authenticated')::text,true);
  PERFORM public.decide_record_change_request(stale_request_id,'approved','Reviewed request; source version checked at execution');
  stale_execution_id:=public.execute_vehicle_record_change(stale_request_id,'vehicle-exec-key-0002');
  ASSERT (SELECT outcome FROM public.record_change_executions WHERE id=stale_execution_id)='stale',
    'Concurrent source update produces a stale execution result';
  ASSERT (SELECT make_model FROM public.vehicle_records WHERE id=vehicle_id)='Updated Model',
    'Stale request cannot overwrite the newer source record';

  -- Driver deactivation is approved and soft: the record and its history remain.
  PERFORM set_config('request.jwt.claims',json_build_object('sub',requester_id,'role','authenticated')::text,true);
  request_id:=public.request_vehicle_record_change(
    b,'driver',driver_id,'delete',NULL,'Driver no longer works with this business','driver-deactivate-key-01'
  );
  PERFORM set_config('request.jwt.claims',json_build_object('sub',reviewer_id,'role','authenticated')::text,true);
  PERFORM public.decide_record_change_request(request_id,'approved','Confirm driver offboarding');
  execution_id:=public.execute_vehicle_record_change(request_id,'driver-exec-key-0001');
  ASSERT (SELECT outcome FROM public.record_change_executions WHERE id=execution_id)='executed',
    'Approved driver deactivation executes';
  ASSERT (SELECT status FROM public.vehicle_drivers WHERE id=driver_id)='inactive',
    'Driver deactivation sets inactive status';
  ASSERT EXISTS(SELECT 1 FROM public.vehicle_drivers WHERE id=driver_id),
    'Driver history is retained; no hard delete occurs';

  -- A member without access to the vehicle's branch cannot request a change.
  PERFORM set_config('request.jwt.claims',json_build_object('sub',requester_id,'role','authenticated')::text,true);
  denied:=false;
  BEGIN
    PERFORM public.request_vehicle_record_change(
      b,'vehicle',(SELECT id FROM public.vehicle_records WHERE business_id=b AND branch_id=br_private LIMIT 1),
      'edit',jsonb_build_object('make_model','Forbidden'),'No access to this branch','private-branch-key-01'
    );
  EXCEPTION WHEN insufficient_privilege THEN denied:=true;
  END;
  ASSERT denied,'Cross-branch vehicle change requests are denied';

  -- Request, decision and execution evidence remains append-only.
  denied:=false;
  BEGIN
    UPDATE public.record_change_requests SET reason='tampered' WHERE id=repeat_request_id;
  EXCEPTION WHEN insufficient_privilege THEN denied:=true;
  END;
  ASSERT denied,'Vehicle change request evidence cannot be edited';
END
$test$;
ROLLBACK;
\echo VEHICLE RECORD CHANGE APPROVAL FLOW TESTS PASSED
