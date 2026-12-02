-- Isolated database only. Verifies inventory cost evidence is protected by the same
-- branch and purchase-price permissions used by the application.
DO $test$
DECLARE
  t text;
  p record;
  fn record;
BEGIN
  FOREACH t IN ARRAY ARRAY[
    'inventory_cost_opening_approvals',
    'inventory_cost_positions',
    'inventory_cost_events'
  ] LOOP
    IF NOT EXISTS (
      SELECT 1 FROM pg_class c
      JOIN pg_namespace n ON n.oid=c.relnamespace
      WHERE n.nspname='public' AND c.relname=t AND c.relrowsecurity
    ) THEN
      RAISE EXCEPTION 'RLS must be enabled on public.%',t;
    END IF;
    IF has_table_privilege('anon','public.'||t,'SELECT')
       OR has_table_privilege('authenticated','public.'||t,'INSERT')
       OR has_table_privilege('authenticated','public.'||t,'UPDATE')
       OR has_table_privilege('authenticated','public.'||t,'DELETE') THEN
      RAISE EXCEPTION 'Unexpected direct table privilege on public.%',t;
    END IF;
    IF NOT has_table_privilege('authenticated','public.'||t,'SELECT') THEN
      RAISE EXCEPTION 'Authenticated read privilege missing on public.%',t;
    END IF;
    SELECT * INTO p FROM pg_policies
     WHERE schemaname='public' AND tablename=t AND cmd='SELECT';
    IF NOT FOUND OR position('can_access_branch' IN coalesce(p.qual,''))=0
       OR position('has_permission' IN coalesce(p.qual,''))=0 THEN
      RAISE EXCEPTION 'Cost table % must require branch access and purchase-price permission',t;
    END IF;
  END LOOP;

  IF NOT EXISTS (
    SELECT 1 FROM pg_trigger tr JOIN pg_class c ON c.oid=tr.tgrelid
    JOIN pg_namespace n ON n.oid=c.relnamespace
    WHERE n.nspname='public' AND c.relname='inventory_cost_events'
      AND tr.tgname='inventory_cost_events_immutable' AND NOT tr.tgisinternal
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_trigger tr JOIN pg_class c ON c.oid=tr.tgrelid
    JOIN pg_namespace n ON n.oid=c.relnamespace
    WHERE n.nspname='public' AND c.relname='inventory_cost_opening_approvals'
      AND tr.tgname='inventory_cost_approvals_immutable' AND NOT tr.tgisinternal
  ) THEN
    RAISE EXCEPTION 'Cost evidence and opening approvals must be append-only';
  END IF;

  SELECT prosecdef INTO fn FROM pg_proc
   WHERE oid='public.record_inventory_cost_event()'::regprocedure;
  IF NOT coalesce(fn.prosecdef,false) THEN
    RAISE EXCEPTION 'Cost event recorder must execute as a protected trigger function';
  END IF;

  RAISE NOTICE 'INVENTORY COSTING SECURITY TESTS PASSED';
END
$test$;
