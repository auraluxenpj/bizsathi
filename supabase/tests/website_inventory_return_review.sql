-- Static security contract for the website return review RPC.
-- Behavioural return ledger and idempotency tests live in website_inventory_reservations.sql.
DO $test$
DECLARE
  fn oid;
  body text;
BEGIN
  SELECT 'public.list_website_inventory_return_candidates(uuid,uuid)'::regprocedure::oid INTO fn;
  IF fn IS NULL THEN
    RAISE EXCEPTION 'Website return review RPC is missing';
  END IF;

  SELECT pg_get_functiondef(fn) INTO body;
  IF NOT EXISTS (SELECT 1 FROM pg_proc WHERE oid=fn AND prosecdef) THEN
    RAISE EXCEPTION 'Website return review must use a protected read function for service-only ledger tables';
  END IF;
  IF position('auth.uid() IS NULL' IN body)=0
     OR position('can_access_branch' IN body)=0
     OR position('has_permission' IN body)=0
     OR position('inventory.view' IN body)=0 THEN
    RAISE EXCEPTION 'Website return review must enforce signed-in membership, branch access and inventory.view';
  END IF;
  IF has_function_privilege('anon',fn,'EXECUTE')
     OR NOT has_function_privilege('authenticated',fn,'EXECUTE') THEN
    RAISE EXCEPTION 'Website return review RPC grants are not least-privilege';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_proc
     WHERE oid=fn AND coalesce(proconfig,'{}') @> ARRAY['search_path=""']
  ) THEN
    RAISE EXCEPTION 'Website return review RPC must pin an empty search path';
  END IF;

  IF to_regprocedure('public.guard_auraluxe_size_authority()') IS NOT NULL
     AND has_function_privilege('anon','public.guard_auraluxe_size_authority()','EXECUTE') THEN
    RAISE EXCEPTION 'Trigger-only AURALUXE size guard must not be callable directly';
  END IF;

  IF has_function_privilege('anon','public.accept_website_inventory_return(uuid,uuid,uuid,text,jsonb)','EXECUTE')
     OR has_function_privilege('authenticated','public.accept_website_inventory_return(uuid,uuid,uuid,text,jsonb)','EXECUTE')
     OR NOT has_function_privilege('service_role','public.accept_website_inventory_return(uuid,uuid,uuid,text,jsonb)','EXECUTE') THEN
    RAISE EXCEPTION 'Return acceptance must remain service-role-only';
  END IF;

  RAISE NOTICE 'WEBSITE INVENTORY RETURN REVIEW SECURITY TESTS PASSED';
END
$test$;
