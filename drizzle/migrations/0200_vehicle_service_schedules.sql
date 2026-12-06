-- 0200: append-only, branch-scoped vehicle service reminders.
BEGIN;
ALTER TABLE public.vehicle_records
  ADD CONSTRAINT vehicle_records_business_id_id_branch_id_key UNIQUE (business_id,id,branch_id);

CREATE TABLE public.vehicle_service_schedules (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id uuid NOT NULL REFERENCES public.businesses(id) ON DELETE RESTRICT,
  branch_id uuid NOT NULL,
  vehicle_id uuid NOT NULL,
  service_name text NOT NULL CHECK (length(btrim(service_name)) BETWEEN 2 AND 80),
  last_service_date date,
  last_service_odometer numeric(12,1) CHECK (last_service_odometer IS NULL OR last_service_odometer >= 0),
  due_date date,
  due_odometer numeric(12,1) CHECK (due_odometer IS NULL OR due_odometer >= 0),
  interval_days integer CHECK (interval_days IS NULL OR interval_days BETWEEN 1 AND 3650),
  interval_km numeric(12,1) CHECK (interval_km IS NULL OR interval_km BETWEEN 1 AND 1000000),
  notes text CHECK (notes IS NULL OR length(notes) <= 1000),
  created_by uuid NOT NULL REFERENCES public.profiles(id) ON DELETE RESTRICT,
  created_at timestamptz NOT NULL DEFAULT now(),
  FOREIGN KEY (business_id,vehicle_id,branch_id) REFERENCES public.vehicle_records(business_id,id,branch_id) ON DELETE RESTRICT,
  FOREIGN KEY (business_id,branch_id) REFERENCES public.branches(business_id,id) ON DELETE RESTRICT,
  CHECK (due_date IS NOT NULL OR due_odometer IS NOT NULL)
);
CREATE INDEX vehicle_service_schedules_business_vehicle_branch_created_idx
  ON public.vehicle_service_schedules(business_id,vehicle_id,branch_id,created_at DESC);
CREATE INDEX vehicle_service_schedules_business_branch_idx
  ON public.vehicle_service_schedules(business_id,branch_id);
CREATE INDEX vehicle_service_schedules_business_created_idx
  ON public.vehicle_service_schedules(business_id,created_at DESC);
CREATE INDEX vehicle_service_schedules_created_by_idx
  ON public.vehicle_service_schedules(created_by);
ALTER TABLE public.vehicle_service_schedules ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.vehicle_service_schedules FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT ON public.vehicle_service_schedules TO authenticated;
CREATE POLICY vehicle_service_schedules_read ON public.vehicle_service_schedules
  FOR SELECT TO authenticated
  USING (public.has_permission(business_id,'expenses.view') AND public.can_access_branch(business_id,branch_id));
CREATE POLICY vehicle_service_schedules_insert ON public.vehicle_service_schedules
  FOR INSERT TO authenticated
  WITH CHECK (public.has_permission(business_id,'expenses.create') AND created_by=(select auth.uid())
    AND public.can_access_branch(business_id,branch_id));
CREATE TRIGGER vehicle_service_schedules_audit AFTER INSERT ON public.vehicle_service_schedules
  FOR EACH ROW EXECUTE FUNCTION public.audit_row();
COMMENT ON TABLE public.vehicle_service_schedules IS
  'Append-only vehicle service reminder history. A newer schedule for the same vehicle and service item supersedes the older reminder in the workspace.';
COMMIT;
