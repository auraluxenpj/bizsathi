-- 0185: keep the vehicle master odometer aligned with the latest recorded activity.
-- Client roles cannot directly update vehicle master rows; this narrow trigger is the
-- only write path and never moves the odometer backwards for historical entries.
CREATE OR REPLACE FUNCTION public.sync_vehicle_current_odometer()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=''
AS $fn$
BEGIN
  IF NEW.odometer IS NULL THEN
    RETURN NEW;
  END IF;

  UPDATE public.vehicle_records
  SET current_odometer = NEW.odometer,
      updated_at = now()
  WHERE business_id = NEW.business_id
    AND id = NEW.vehicle_id
    AND current_odometer < NEW.odometer;

  RETURN NEW;
END
$fn$;

REVOKE ALL ON FUNCTION public.sync_vehicle_current_odometer() FROM PUBLIC, anon, authenticated;

CREATE TRIGGER vehicle_activity_sync_current_odometer
AFTER INSERT ON public.vehicle_activity_logs
FOR EACH ROW
WHEN (NEW.odometer IS NOT NULL)
EXECUTE FUNCTION public.sync_vehicle_current_odometer();

COMMENT ON FUNCTION public.sync_vehicle_current_odometer() IS
  'Maintains vehicle_records.current_odometer from activity logs; historical lower readings never reduce the master odometer.';
