-- Isolated disposable PostgreSQL only. All fixture rows are rolled back.
BEGIN;
DO $test$
DECLARE
  requester_id uuid:=gen_random_uuid();
  reviewer_id uuid:=gen_random_uuid();
  b uuid:='d2a8f9a5-07f7-4c1c-8bb2-1a20a0d7f206';
  br uuid;
  vehicle_id uuid;
  schedule_id uuid;
  edit_request uuid;
  cancel_request uuid;
  decision_id uuid;
  execution_id uuid;
  before_version text;
BEGIN
  INSERT INTO auth.users(id,email,email_confirmed_at,raw_user_meta_data,created_at,updated_at)
  VALUES
    (requester_id,'vehicle-schedule-requester+'||requester_id||'@example.invalid',now(),'{}',now(),now()),
    (reviewer_id,'vehicle-schedule-reviewer+'||reviewer_id||'@example.invalid',now(),'{}',now(),now());
  INSERT INTO public.businesses(id,name,created_by) VALUES(b,'Vehicle Schedule Approval Test',requester_id);
  INSERT INTO public.business_settings(business_id) VALUES(b);
  PERFORM public.seed_business_access_roles(b);
  INSERT INTO public.business_memberships(business_id,user_id,role_code,status)
  VALUES(b,requester_id,'admin','active');
  INSERT INTO public.business_member_access_roles(business_id,user_id,role_id,assigned_by,is_default)
  SELECT b,requester_id,r.id,requester_id,true FROM public.business_access_roles r
  WHERE r.business_id=b AND r.code='legacy_admin'
  ON CONFLICT (business_id,user_id,role_id) DO NOTHING;
  INSERT INTO public.business_access_role_permissions(business_id,role_id,permission)
  SELECT b,r.id,p.permission FROM public.business_access_roles r
  CROSS JOIN (VALUES('expenses.view'),('expenses.create'),('expenses.edit')) p(permission)
  WHERE r.business_id=b AND r.code='legacy_admin' ON CONFLICT DO NOTHING;

  PERFORM set_config('request.jwt.claims',json_build_object('sub',requester_id,'role','authenticated')::text,true);
  INSERT INTO public.branches(business_id,code,name) VALUES(b,'MAIN','Main') RETURNING id INTO br;
  INSERT INTO public.branch_memberships(business_id,branch_id,user_id,granted_by)
  VALUES(b,br,requester_id,requester_id);
  INSERT INTO public.vehicle_records(business_id,branch_id,registration_number,make_model,created_by)
  VALUES(b,br,'TEST-APP-206','Approval Test Vehicle',requester_id) RETURNING id INTO vehicle_id;
  SET LOCAL ROLE authenticated;
  ASSERT auth.uid()=requester_id, 'Requester JWT identity is active';
  ASSERT public.has_permission(b,'expenses.create'), 'Requester has vehicle create permission';
  ASSERT public.has_permission(b,'expenses.edit'), 'Requester has vehicle edit permission';
  ASSERT public.can_access_branch(b,br), 'Requester can access the service reminder branch';
  INSERT INTO public.vehicle_service_schedules(
    business_id,branch_id,vehicle_id,service_name,last_service_date,last_service_odometer,
    due_date,due_odometer,interval_days,interval_km,notes,created_by
  ) VALUES(b,br,vehicle_id,'Engine oil','2026-11-01',1000,'2027-02-01',5000,90,4000,'Original',requester_id)
  RETURNING id,updated_at::text INTO schedule_id,before_version;

  ASSERT has_table_privilege('authenticated','public.vehicle_service_schedules','SELECT'),
    'Authenticated users can read scoped service reminders';
  ASSERT has_table_privilege('authenticated','public.vehicle_service_schedules','INSERT'),
    'Authorized users can create service reminders';
  ASSERT NOT has_table_privilege('authenticated','public.vehicle_service_schedules','UPDATE'),
    'Direct update remains revoked';
  ASSERT NOT has_table_privilege('authenticated','public.vehicle_service_schedules','DELETE'),
    'Direct delete remains revoked';
  ASSERT (SELECT is_active FROM public.record_change_action_registry
    WHERE scope_kind='business' AND domain_code='vehicles'
      AND action_code='vehicle_service_schedule_edit'),
    'Edit action is registered and active only with its adapter';

  edit_request:=public.request_vehicle_service_schedule_change(
    b,schedule_id,'edit','{"service_name":"Engine oil and filter","due_odometer":5500}'::jsonb,
    'Correct service interval after workshop review','svc-edit-key-0001'
  );
  ASSERT (SELECT service_name='Engine oil' AND due_odometer=5000
    FROM public.vehicle_service_schedules WHERE id=schedule_id),
    'Pending request does not mutate source reminder';

  BEGIN
    UPDATE public.vehicle_service_schedules SET service_name='Unauthorized'
    WHERE id=schedule_id;
    RAISE EXCEPTION 'Direct update unexpectedly succeeded';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;

  RESET ROLE;
  INSERT INTO public.business_memberships(business_id,user_id,role_code,status)
  VALUES(b,reviewer_id,'admin','active');
  INSERT INTO public.business_member_access_roles(business_id,user_id,role_id,assigned_by,is_default)
  SELECT b,reviewer_id,r.id,requester_id,true FROM public.business_access_roles r
  WHERE r.business_id=b AND r.code='legacy_admin'
  ON CONFLICT (business_id,user_id,role_id) DO NOTHING;
  INSERT INTO public.branch_memberships(business_id,branch_id,user_id,granted_by)
  VALUES(b,br,reviewer_id,requester_id);
  PERFORM set_config('request.jwt.claims',json_build_object('sub',reviewer_id,'role','authenticated')::text,true);
  SET LOCAL ROLE authenticated;
  decision_id:=public.decide_record_change_request(edit_request,'approved','Verified against workshop receipt');
  execution_id:=public.execute_vehicle_service_schedule_change(edit_request,'svc-exec-key-0001');
  ASSERT (SELECT service_name='Engine oil and filter' AND due_odometer=5500
    FROM public.vehicle_service_schedules WHERE id=schedule_id),
    'Independent approval applies the proposed reminder changes';
  ASSERT (SELECT outcome='executed' AND source_version_before=before_version
    FROM public.record_change_executions WHERE id=execution_id),
    'Execution evidence records before/after version';
  ASSERT public.execute_vehicle_service_schedule_change(edit_request,'svc-exec-key-0001')=execution_id,
    'Execution retry is idempotent';

  PERFORM set_config('request.jwt.claims',json_build_object('sub',requester_id,'role','authenticated')::text,true);
  cancel_request:=public.request_vehicle_service_schedule_change(
    b,schedule_id,'cancel',NULL,'Reminder is no longer applicable','svc-cancel-key-0001'
  );
  PERFORM set_config('request.jwt.claims',json_build_object('sub',reviewer_id,'role','authenticated')::text,true);
  PERFORM public.decide_record_change_request(cancel_request,'rejected','Reminder remains valid');
  ASSERT (SELECT status='active' FROM public.vehicle_service_schedules WHERE id=schedule_id),
    'Rejected cancellation is a no-op';

  PERFORM set_config('request.jwt.claims',json_build_object('sub',requester_id,'role','authenticated')::text,true);
  cancel_request:=public.request_vehicle_service_schedule_change(
    b,schedule_id,'cancel',NULL,'Reminder has been replaced by the new service plan','svc-cancel-key-0002'
  );
  PERFORM set_config('request.jwt.claims',json_build_object('sub',reviewer_id,'role','authenticated')::text,true);
  PERFORM public.decide_record_change_request(cancel_request,'approved','Cancellation is justified');
  PERFORM public.execute_vehicle_service_schedule_change(cancel_request,'svc-cancel-exec-0002');
  ASSERT (SELECT status='cancelled' FROM public.vehicle_service_schedules WHERE id=schedule_id),
    'Approved cancellation marks the reminder cancelled without deleting history';
END
$test$;
ROLLBACK;
