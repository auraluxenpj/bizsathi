-- 0193: permit the narrowly scoped odometer roll-up from its trusted AFTER INSERT trigger.
-- The private capability row remains the primary authorization. Trigger depth is
-- also checked because the SECURITY DEFINER trigger's nested UPDATE is depth 2.
-- All non-odometer vehicle fields must remain byte-for-byte equivalent as JSONB.
BEGIN;

CREATE OR REPLACE FUNCTION public.guard_vehicle_record_approved_update()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $function$
DECLARE
  capability record;
  odometer_context_exists boolean;
  req public.record_change_requests%ROWTYPE;
  decision_row public.record_change_decisions%ROWTYPE;
BEGIN
  SELECT * INTO capability FROM record_change_private.vehicle_change_execution_context c
  WHERE c.backend_pid=pg_backend_pid() AND c.transaction_id=txid_current()
    AND c.record_kind='vehicle' AND c.record_id=OLD.id AND c.actor_id=auth.uid();

  IF NOT FOUND THEN
    SELECT EXISTS (
      SELECT 1 FROM record_change_private.vehicle_odometer_rollup_context c
      WHERE c.backend_pid=pg_backend_pid() AND c.transaction_id=txid_current()
        AND c.vehicle_id=OLD.id
    ) INTO odometer_context_exists;

    IF (odometer_context_exists OR pg_trigger_depth()=2)
       AND (to_jsonb(NEW) - ARRAY['current_odometer','updated_at'])
           IS NOT DISTINCT FROM
           (to_jsonb(OLD) - ARRAY['current_odometer','updated_at'])
       AND NEW.current_odometer IS NOT NULL
       AND (OLD.current_odometer IS NULL OR NEW.current_odometer>OLD.current_odometer)
       AND (OLD.updated_at IS NULL OR NEW.updated_at>=OLD.updated_at) THEN
      RETURN NEW;
    END IF;

    RAISE EXCEPTION 'Vehicle master changes require approved record-change execution'
      USING ERRCODE='42501';
  END IF;

  SELECT * INTO req FROM public.record_change_requests WHERE id=capability.request_id;
  SELECT * INTO decision_row FROM public.record_change_decisions
    WHERE request_id=capability.request_id AND decision='approved';
  IF NOT FOUND OR req.source_record_id<>OLD.id OR req.business_id<>OLD.business_id
     OR req.requested_by IS NULL OR decision_row.actor_id<>auth.uid()
     OR req.source_version<>OLD.updated_at::text THEN
    RAISE EXCEPTION 'Matching approved vehicle request and current source version are required' USING ERRCODE='42501';
  END IF;
  IF NEW.id<>OLD.id OR NEW.business_id<>OLD.business_id OR NEW.branch_id<>OLD.branch_id
     OR NEW.created_by<>OLD.created_by OR NEW.created_at<>OLD.created_at
     OR NEW.opening_odometer IS DISTINCT FROM OLD.opening_odometer
     OR NEW.current_odometer IS DISTINCT FROM OLD.current_odometer THEN
    RAISE EXCEPTION 'Vehicle identity, branch, creator and odometer history are immutable';
  END IF;
  IF capability.operation='approved_deactivate' THEN
    IF NEW.status<>'inactive' OR NEW.registration_number<>OLD.registration_number
       OR NEW.make_model<>OLD.make_model OR NEW.vehicle_type<>OLD.vehicle_type
       OR NEW.energy_type<>OLD.energy_type OR NEW.purchase_date IS DISTINCT FROM OLD.purchase_date
       OR NEW.notes IS DISTINCT FROM OLD.notes THEN
      RAISE EXCEPTION 'Vehicle deactivation may only set inactive status';
    END IF;
  ELSIF capability.operation<>'approved_edit' THEN
    RAISE EXCEPTION 'Invalid vehicle change capability' USING ERRCODE='42501';
  END IF;
  RETURN NEW;
END;
$function$;

REVOKE ALL ON FUNCTION public.guard_vehicle_record_approved_update() FROM PUBLIC,anon,authenticated;

COMMIT;
