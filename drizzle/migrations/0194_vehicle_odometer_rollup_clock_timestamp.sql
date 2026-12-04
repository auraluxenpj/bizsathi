-- 0194: use a wall-clock timestamp for odometer roll-up updates.
-- now() is fixed at transaction start and can be older than a vehicle.updated_at
-- written earlier in the same transaction, causing the monotonic guard to reject
-- an otherwise valid odometer-only update.
BEGIN;

CREATE OR REPLACE FUNCTION public.sync_vehicle_current_odometer()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $odometer$
BEGIN
  IF NEW.odometer IS NULL THEN RETURN NEW; END IF;

  INSERT INTO record_change_private.vehicle_odometer_rollup_context
    (backend_pid,transaction_id,vehicle_id)
  SELECT pg_backend_pid(),txid_current(),v.id
  FROM public.vehicle_records v
  WHERE v.business_id=NEW.business_id AND v.id=NEW.vehicle_id
    AND (v.current_odometer IS NULL OR v.current_odometer<NEW.odometer)
  ON CONFLICT (backend_pid,transaction_id,vehicle_id) DO NOTHING;

  UPDATE public.vehicle_records
  SET current_odometer=NEW.odometer,updated_at=clock_timestamp()
  WHERE business_id=NEW.business_id AND id=NEW.vehicle_id
    AND (current_odometer IS NULL OR current_odometer<NEW.odometer);

  DELETE FROM record_change_private.vehicle_odometer_rollup_context
  WHERE backend_pid=pg_backend_pid() AND transaction_id=txid_current()
    AND vehicle_id=NEW.vehicle_id;
  RETURN NEW;
END
$odometer$;

REVOKE ALL ON FUNCTION public.sync_vehicle_current_odometer() FROM PUBLIC,anon,authenticated;

COMMIT;
