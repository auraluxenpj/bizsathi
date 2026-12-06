-- Isolated disposable PostgreSQL only. Read-only security regression checks.
DO $test$
BEGIN
  ASSERT to_regclass('public.vehicle_service_schedules') IS NOT NULL, 'Schedule table exists';
  ASSERT (SELECT relrowsecurity FROM pg_class WHERE oid='public.vehicle_service_schedules'::regclass), 'RLS is enabled';
  ASSERT has_table_privilege('authenticated','public.vehicle_service_schedules','SELECT'), 'Authenticated SELECT grant exists';
  ASSERT has_table_privilege('authenticated','public.vehicle_service_schedules','INSERT'), 'Authenticated INSERT grant exists';
  ASSERT NOT has_table_privilege('authenticated','public.vehicle_service_schedules','UPDATE'), 'Schedule history is append-only';
  ASSERT NOT has_table_privilege('authenticated','public.vehicle_service_schedules','DELETE'), 'Schedule history cannot be deleted';
  ASSERT EXISTS (SELECT 1 FROM pg_policies WHERE schemaname='public' AND tablename='vehicle_service_schedules' AND policyname='vehicle_service_schedules_read'), 'Read policy exists';
  ASSERT EXISTS (SELECT 1 FROM pg_policies WHERE schemaname='public' AND tablename='vehicle_service_schedules' AND policyname='vehicle_service_schedules_insert'), 'Insert policy exists';
END
$test$;
