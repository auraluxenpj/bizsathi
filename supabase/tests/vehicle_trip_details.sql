-- Isolated disposable PostgreSQL only. All fixture rows are rolled back.
BEGIN;
DO $test$
<<test_block>>
DECLARE
  owner_id uuid:=gen_random_uuid();
  b uuid:='c0f0ed15-97e4-4859-ac8f-a2d4e81f5b01';
  br uuid;
  vehicle_id uuid;
  trip_id uuid;
  denied boolean:=false;
BEGIN
  INSERT INTO auth.users(id,email,email_confirmed_at,raw_user_meta_data,created_at,updated_at)
  VALUES(owner_id,'vehicle-trip-test+'||owner_id||'@example.invalid',now(),'{}',now(),now());
  INSERT INTO public.businesses(id,name,created_by) VALUES(b,'Vehicle Trip Detail Test',owner_id);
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
  ASSERT public.has_permission(b,'expenses.create'), 'Owner has vehicle activity create permission';
  ASSERT public.can_access_branch(b,br), 'Owner can access the vehicle branch';

  INSERT INTO public.vehicle_records(business_id,branch_id,registration_number,make_model,opening_odometer,current_odometer,created_by)
  VALUES(b,br,'TEST-TRIP-01','Trip Detail Test Vehicle',1000,1000,owner_id) RETURNING id INTO vehicle_id;

  INSERT INTO public.vehicle_activity_logs(
    business_id,vehicle_id,activity_type,activity_date,odometer,
    trip_start_odometer,trip_end_odometer,trip_origin,trip_destination,trip_purpose,
    amount,location,description,created_by
  ) VALUES(
    b,vehicle_id,'trip',current_date,1120,
    1000,1120,'Nepalgunj','Kohalpur','Customer delivery',
    0,'Kohalpur','Customer delivery',owner_id
  ) RETURNING id INTO trip_id;

  ASSERT EXISTS(
    SELECT 1 FROM public.vehicle_activity_logs l
    WHERE l.id=trip_id AND l.trip_distance_km=120
      AND l.odometer=1120 AND l.trip_origin='Nepalgunj'
      AND l.trip_destination='Kohalpur'
  ), 'Trip route, end odometer and generated distance are stored';
  ASSERT EXISTS(
    SELECT 1 FROM public.vehicle_records v
    WHERE v.id=vehicle_id AND v.current_odometer=1120
  ), 'Trip end odometer advances the existing monotonic vehicle odometer roll-up';

  INSERT INTO public.vehicle_activity_logs(
    business_id,vehicle_id,activity_type,activity_date,odometer,amount,created_by
  ) VALUES(b,vehicle_id,'trip',current_date,1100,0,owner_id);
  ASSERT EXISTS(
    SELECT 1 FROM public.vehicle_activity_logs l
    WHERE l.vehicle_id=vehicle_id AND l.activity_type='trip'
      AND l.odometer=1100 AND l.trip_distance_km IS NULL
  ), 'Legacy trip logs without structured details remain valid';
  ASSERT (SELECT current_odometer=1120 FROM public.vehicle_records WHERE id=vehicle_id),
    'Historical lower trip odometer does not move the master reading backwards';

  denied:=false;
  BEGIN
    INSERT INTO public.vehicle_activity_logs(
      business_id,vehicle_id,activity_type,activity_date,odometer,
      trip_start_odometer,trip_end_odometer,trip_origin,trip_destination,trip_purpose,
      amount,created_by
    ) VALUES(
      b,vehicle_id,'trip',current_date,1050,
      1100,1050,'Kohalpur','Nepalgunj','Invalid reverse odometer',
      0,owner_id
    );
  EXCEPTION WHEN check_violation THEN denied:=true;
  END;
  ASSERT denied, 'Trip end odometer cannot be lower than trip start odometer';

  denied:=false;
  BEGIN
    INSERT INTO public.vehicle_activity_logs(
      business_id,vehicle_id,activity_type,activity_date,odometer,
      trip_start_odometer,amount,created_by
    ) VALUES(b,vehicle_id,'fuel',current_date,1130,1100,100,owner_id);
  EXCEPTION WHEN check_violation THEN denied:=true;
  END;
  ASSERT denied, 'Trip-specific fields cannot be attached to non-trip activity';

  ASSERT (SELECT current_odometer=1120 FROM public.vehicle_records WHERE id=vehicle_id),
    'Rejected trip data does not alter the current odometer';
END
$test$;
ROLLBACK;
