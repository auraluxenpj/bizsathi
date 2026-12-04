-- Adapter staging guard: party handlers remain unavailable until the client migration.
BEGIN;
DO $test$
BEGIN
  ASSERT NOT EXISTS (
    SELECT 1 FROM public.record_change_action_registry
    WHERE scope_kind='business' AND domain_code='parties' AND is_active
  ), 'Party record-change actions must remain inactive until the UI and legacy writers are migrated';
  ASSERT NOT EXISTS (
    SELECT 1 FROM pg_trigger t
    JOIN pg_class c ON c.oid=t.tgrelid
    JOIN pg_namespace n ON n.oid=c.relnamespace
    WHERE n.nspname='public' AND c.relname='parties'
      AND NOT t.tgisinternal AND t.tgname='parties_approval_guard'
  ), 'Party direct-update guard must not be installed before legacy writers migrate';
  ASSERT to_regprocedure('public.request_party_record_change(uuid,uuid,text,jsonb,text,text)') IS NOT NULL,
    'Party request adapter source is present';
  ASSERT to_regprocedure('public.execute_party_record_change(uuid,text)') IS NOT NULL,
    'Party execution adapter source is present';
END
$test$;
ROLLBACK;
\echo PARTY RECORD CHANGE ADAPTER STAGING GUARDS PASSED
