-- 0201: explicitly remove inherited table grants from authenticated users.
BEGIN;
REVOKE ALL ON public.vehicle_service_schedules FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT ON public.vehicle_service_schedules TO authenticated;
COMMIT;
