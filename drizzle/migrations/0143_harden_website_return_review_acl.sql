-- 0143: harden the website return review function search path and trigger-only size guard ACL.
ALTER FUNCTION public.list_website_inventory_return_candidates(uuid,uuid)
  SET search_path TO '';

-- Trigger functions execute through their table trigger and do not need direct RPC grants.
DO $revoke_size_guard$
BEGIN
  IF to_regprocedure('public.guard_auraluxe_size_authority()') IS NOT NULL THEN
    REVOKE ALL ON FUNCTION public.guard_auraluxe_size_authority() FROM PUBLIC, anon, authenticated;
  END IF;
END
$revoke_size_guard$;
