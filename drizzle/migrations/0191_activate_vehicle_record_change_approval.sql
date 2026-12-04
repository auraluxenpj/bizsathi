-- 0191: enable vehicle and driver approval actions after their UI and write guards are tracked.
-- Financial activity/loan/EMI actions remain unregistered and unavailable.
BEGIN;

DO $activation$
DECLARE enabled_count integer;
BEGIN
  UPDATE public.record_change_action_registry
  SET is_active=true
  WHERE scope_kind='business' AND domain_code='vehicles'
    AND permission_key='expenses.edit'
    AND (action_code,operation,handler_key) IN (
      ('vehicle_edit','edit','vehicles.vehicle.edit'),
      ('vehicle_deactivate','delete','vehicles.vehicle.deactivate'),
      ('driver_edit','edit','vehicles.driver.edit'),
      ('driver_deactivate','delete','vehicles.driver.deactivate')
    );
  GET DIAGNOSTICS enabled_count=ROW_COUNT;
  IF enabled_count<>4 THEN
    RAISE EXCEPTION 'Expected to activate exactly four verified vehicle/driver approval actions; activated %',enabled_count;
  END IF;
END;
$activation$;

COMMIT;
