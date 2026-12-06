-- Isolated disposable PostgreSQL only. All fixture rows are rolled back.
BEGIN;
DO $test$
<<test_block>>
DECLARE
  owner_id uuid:=gen_random_uuid();
  business_id uuid:=gen_random_uuid();
  branch_id uuid;
  vehicle_id uuid;
  schedule_id uuid;
BEGIN
  INSERT INTO auth.users(id,email,email_confirmed_at,raw_user_meta_data,created_at,updated_at)
  VALUES(owner_id,'vehicle-service-test+'||owner_id||'@example.invalid',now(),'{}',now(),now());
  INSERT INTO public.businesses(id,name,created_by) VALUES(business_id,'Vehicle Service Schedule Test',owner_id);
  INSERT INTO public.business_settings(business_id) VALUES(business_id);
  PERFORM public.seed_business_access_roles(business_id);
  INSERT INTO public.business_memberships(business_id,user_id,role_code,status)
  VALUES(business_id,owner_id,'admin','active');
  INSERT INTO public.business_member_access_roles(business_id,user_id,role_id,assigned_by,is_default)
  SELECT test_block.business_id,owner_id,r.id,owner_id,true FROM public.business_access_roles r
  WHERE r.business_id=test_block.business_id AND r.code='legacy_admin'
  ON CONFLICT (business_id,user_id,role_id) DO NOTHING;
  INSERT INTO public.business_access_role_permissions(business_id,role_id,permission)
  SELECT test_block.business_id,r.id,p.permission FROM public.business_access_roles r
  CROSS JOIN (VALUES('expenses.view'),('expenses.create')) p(permission)
  WHERE r.business_id=test_block.business_id AND r.code='legacy_admin' ON CONFLICT DO NOTHING;
  PERFORM set_config('request.jwt.claims',json_build_object('sub',owner_id,'role','authenticated')::text,true);
  INSERT INTO public.branches(business_id,code,name) VALUES(business_id,'MAIN','Main') RETURNING id INTO branch_id;
  INSERT INTO public.branch_memberships(business_id,branch_id,user_id,granted_by)
  VALUES(business_id,branch_id,owner_id,owner_id);
  SET LOCAL ROLE authenticated;
  INSERT INTO public.vehicle_records(business_id,branch_id,registration_number,make_model,created_by)
  VALUES(business_id,branch_id,'TEST-SVC-01','Service Schedule Test Vehicle',owner_id) RETURNING id INTO vehicle_id;
  SET LOCAL ROLE authenticated;
  INSERT INTO public.vehicle_service_schedules(business_id,branch_id,vehicle_id,service_name,last_service_date,last_service_odometer,due_date,due_odometer,interval_days,interval_km,created_by)
  VALUES(business_id,branch_id,vehicle_id,'Engine oil','2026-11-01',1000,'2027-02-01',5000,90,4000,owner_id)
  RETURNING id INTO schedule_id;
  ASSERT EXISTS(SELECT 1 FROM public.vehicle_service_schedules WHERE id=schedule_id AND business_id=test_block.business_id),
    'Authorized branch user can create and read a reminder for their vehicle';
  ASSERT NOT has_table_privilege('authenticated','public.vehicle_service_schedules','UPDATE'),
    'Reminder history cannot be updated directly';
  ASSERT NOT has_table_privilege('authenticated','public.vehicle_service_schedules','DELETE'),
    'Reminder history cannot be deleted directly';
  ASSERT EXISTS(SELECT 1 FROM pg_policies WHERE schemaname='public' AND tablename='vehicle_service_schedules' AND policyname='vehicle_service_schedules_read'),
    'Branch-scoped read policy exists';
  ASSERT EXISTS(SELECT 1 FROM pg_policies WHERE schemaname='public' AND tablename='vehicle_service_schedules' AND policyname='vehicle_service_schedules_insert'),
    'Branch-scoped insert policy exists';
END
$test$;
ROLLBACK;
