-- Isolated disposable PostgreSQL only. All fixture rows are rolled back.
BEGIN;
DO $test$
<<test_block>>
DECLARE
  owner_id uuid:=gen_random_uuid();
  b uuid:='c0f0ed15-97e4-4859-ac8f-a2d4e81f5b01';
  br uuid;
  vehicle_id uuid;
  schedule_id uuid;
BEGIN
  INSERT INTO auth.users(id,email,email_confirmed_at,raw_user_meta_data,created_at,updated_at)
  VALUES(owner_id,'vehicle-service-test+'||owner_id||'@example.invalid',now(),'{}',now(),now());
  INSERT INTO public.businesses(id,name,created_by) VALUES(b,'Vehicle Service Schedule Test',owner_id);
  INSERT INTO public.business_settings(business_id) VALUES(b);
  PERFORM public.seed_business_access_roles(b);
  INSERT INTO public.business_memberships(business_id,user_id,role_code,status)
  VALUES(b,owner_id,'admin','active');
  INSERT INTO public.business_member_access_roles(business_id,user_id,role_id,assigned_by,is_default)
  SELECT b,owner_id,r.id,owner_id,true FROM public.business_access_roles r
  WHERE r.business_id=b AND r.code='legacy_admin'
  ON CONFLICT (business_id,user_id,role_id) DO NOTHING;
  INSERT INTO public.business_access_role_permissions(business_id,role_id,permission)
  SELECT b,r.id,p.permission FROM public.business_access_roles r
  CROSS JOIN (VALUES('expenses.view'),('expenses.create')) p(permission)
  WHERE r.business_id=b AND r.code='legacy_admin' ON CONFLICT DO NOTHING;
  PERFORM set_config('request.jwt.claims',json_build_object('sub',owner_id,'role','authenticated')::text,true);
  INSERT INTO public.branches(business_id,code,name) VALUES(b,'MAIN','Main') RETURNING id INTO br;
  INSERT INTO public.branch_memberships(business_id,branch_id,user_id,granted_by)
  VALUES(b,br,owner_id,owner_id);
  SET LOCAL ROLE authenticated;
  ASSERT auth.uid()=owner_id, 'Test owner identity is active';
  ASSERT public.has_permission(b,'expenses.create'), 'Owner has vehicle create permission';
  ASSERT public.can_access_branch(b,br), 'Owner can access the vehicle branch';
  INSERT INTO public.vehicle_records(business_id,branch_id,registration_number,make_model,created_by)
  VALUES(b,br,'TEST-SVC-01','Service Schedule Test Vehicle',owner_id) RETURNING id INTO vehicle_id;
  INSERT INTO public.vehicle_service_schedules(business_id,branch_id,vehicle_id,service_name,last_service_date,last_service_odometer,due_date,due_odometer,interval_days,interval_km,created_by)
  VALUES(b,br,vehicle_id,'Engine oil','2026-11-01',1000,'2027-02-01',5000,90,4000,owner_id)
  RETURNING id INTO schedule_id;
  ASSERT EXISTS(SELECT 1 FROM public.vehicle_service_schedules s WHERE s.id=schedule_id AND s.business_id=b),
    'Authorized branch user can create and read a reminder for their vehicle';
  ASSERT NOT has_table_privilege('authenticated','public.vehicle_service_schedules','UPDATE'),
    'Reminder history cannot be updated directly';
  ASSERT NOT has_table_privilege('authenticated','public.vehicle_service_schedules','DELETE'),
    'Reminder history cannot be deleted directly';
END
$test$;
ROLLBACK;
