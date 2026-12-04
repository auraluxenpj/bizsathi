-- Adapter staging guard: quotation handlers remain unavailable until the client migration.
BEGIN;
DO $test$
BEGIN
  ASSERT NOT EXISTS (
    SELECT 1 FROM public.record_change_action_registry
    WHERE scope_kind='business' AND domain_code='quotations' AND is_active
  ), 'Quotation record-change actions must remain inactive until the quotation UI is migrated';
  ASSERT NOT EXISTS (
    SELECT 1 FROM pg_trigger t
    JOIN pg_class c ON c.oid=t.tgrelid
    JOIN pg_namespace n ON n.oid=c.relnamespace
    WHERE n.nspname='public' AND c.relname='quotations'
      AND NOT t.tgisinternal AND t.tgname='quotations_approval_guard'
  ), 'Quotation direct-update guard must not be installed before the UI migrates';
  ASSERT to_regprocedure('public.request_quotation_record_change(uuid,uuid,jsonb,text,text)') IS NOT NULL,
    'Quotation request adapter source is present';
  ASSERT to_regprocedure('public.execute_quotation_record_change(uuid,text)') IS NOT NULL,
    'Quotation execution adapter source is present';
END
$test$;
ROLLBACK;
\echo QUOTATION RECORD CHANGE ADAPTER STAGING GUARDS PASSED
