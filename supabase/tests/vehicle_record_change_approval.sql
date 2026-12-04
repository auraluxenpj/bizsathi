-- Isolated disposable PostgreSQL only. The vehicle adapter is staged and inactive.
BEGIN;
DO $test$
DECLARE
  action_count integer;
BEGIN
  SELECT count(*) INTO action_count
  FROM public.record_change_action_registry
  WHERE scope_kind='business' AND domain_code='vehicles'
    AND action_code IN ('vehicle_edit','vehicle_deactivate','driver_edit','driver_deactivate')
    AND operation IN ('edit','delete') AND permission_key='expenses.edit'
    AND is_active=false;
  ASSERT action_count=4, 'All four vehicle/driver approval actions are registered but inactive';

  ASSERT to_regprocedure('public.request_vehicle_record_change(uuid,text,uuid,text,jsonb,text,text)') IS NOT NULL,
    'Vehicle/driver approval request adapter exists';
  ASSERT to_regprocedure('public.execute_vehicle_record_change(uuid,text)') IS NOT NULL,
    'Vehicle/driver approved execution adapter exists';
  ASSERT to_regprocedure('public.list_vehicle_record_change_requests(uuid)') IS NOT NULL,
    'Vehicle approval queue reader exists';
  ASSERT to_regprocedure('public.decide_record_change_request(uuid,text,text)') IS NOT NULL,
    'Vehicle approval uses the common authority decision RPC';

  ASSERT EXISTS (
    SELECT 1 FROM pg_trigger t
    JOIN pg_class c ON c.oid=t.tgrelid
    JOIN pg_namespace n ON n.oid=c.relnamespace
    WHERE n.nspname='public' AND c.relname='vehicle_records'
      AND NOT t.tgisinternal AND t.tgname='vehicle_records_approved_update'
  ), 'Vehicle master update guard is installed';
  ASSERT EXISTS (
    SELECT 1 FROM pg_trigger t
    JOIN pg_class c ON c.oid=t.tgrelid
    JOIN pg_namespace n ON n.oid=c.relnamespace
    WHERE n.nspname='public' AND c.relname='vehicle_drivers'
      AND NOT t.tgisinternal AND t.tgname='vehicle_drivers_approved_update'
  ), 'Driver update guard is installed';

  ASSERT NOT has_table_privilege('authenticated','public.vehicle_records','UPDATE'),
    'Vehicle master updates are not directly granted to clients';
  ASSERT NOT has_table_privilege('authenticated','public.vehicle_records','DELETE'),
    'Vehicle master hard deletion is not granted to clients';
  ASSERT NOT has_table_privilege('authenticated','public.vehicle_drivers','UPDATE'),
    'Driver updates are not directly granted to clients';
  ASSERT NOT has_table_privilege('authenticated','public.vehicle_drivers','DELETE'),
    'Driver hard deletion is not granted to clients';

  ASSERT NOT has_table_privilege('authenticated','public.record_change_requests','INSERT'),
    'Requests are written only through domain adapters';
  ASSERT NOT has_table_privilege('authenticated','public.record_change_decisions','INSERT'),
    'Decisions are written only through the authority RPC';
  ASSERT NOT has_table_privilege('authenticated','public.record_change_executions','INSERT'),
    'Execution evidence is written only through domain adapters';

  ASSERT NOT EXISTS (
    SELECT 1 FROM public.record_change_action_registry
    WHERE scope_kind='business' AND domain_code='vehicles' AND is_active
  ), 'No vehicle approval action is enabled before the UI and legacy-writer migration';
END
$test$;
ROLLBACK;
\echo VEHICLE RECORD CHANGE APPROVAL STAGING TESTS PASSED
