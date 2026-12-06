-- 0202: tune vehicle service schedule foreign-key indexes and RLS actor check.
BEGIN;
DROP INDEX IF EXISTS public.vehicle_service_schedules_business_vehicle_idx;
DROP INDEX IF EXISTS public.vehicle_service_schedules_due_date_idx;
CREATE INDEX IF NOT EXISTS vehicle_service_schedules_business_vehicle_branch_created_idx
  ON public.vehicle_service_schedules(business_id,vehicle_id,branch_id,created_at DESC);
CREATE INDEX IF NOT EXISTS vehicle_service_schedules_business_branch_idx
  ON public.vehicle_service_schedules(business_id,branch_id);
CREATE INDEX IF NOT EXISTS vehicle_service_schedules_business_created_idx
  ON public.vehicle_service_schedules(business_id,created_at DESC);
CREATE INDEX IF NOT EXISTS vehicle_service_schedules_created_by_idx
  ON public.vehicle_service_schedules(created_by);
DROP POLICY IF EXISTS vehicle_service_schedules_insert ON public.vehicle_service_schedules;
CREATE POLICY vehicle_service_schedules_insert ON public.vehicle_service_schedules
  FOR INSERT TO authenticated
  WITH CHECK (public.has_permission(business_id,'expenses.create')
    AND created_by=(select auth.uid())
    AND public.can_access_branch(business_id,branch_id));
COMMIT;
