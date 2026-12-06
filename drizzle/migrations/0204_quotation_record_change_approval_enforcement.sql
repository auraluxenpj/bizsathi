-- 0204: activate approved quotation edits while preserving the dedicated conversion transition.
BEGIN;

DO $guard$
BEGIN
  IF to_regprocedure('public.guard_quotation_approved_update()') IS NULL
     OR to_regprocedure('public.request_quotation_record_change(uuid,uuid,jsonb,text,text)') IS NULL
     OR to_regprocedure('public.execute_quotation_record_change(uuid,text)') IS NULL
     OR to_regprocedure('public.list_quotation_record_change_requests(uuid)') IS NULL
     OR to_regclass('record_change_private.quotation_change_execution_context') IS NULL THEN
    RAISE EXCEPTION 'The complete quotation approval adapter must exist before activation';
  END IF;
  IF (SELECT count(*) FROM public.record_change_action_registry
      WHERE scope_kind='business' AND domain_code='quotations'
        AND action_code='quotation_edit' AND operation='edit'
        AND handler_key='commerce.quotation.edit' AND permission_key='sales.edit')<>1 THEN
    RAISE EXCEPTION 'Expected exactly one correctly mapped quotation edit action';
  END IF;
END;
$guard$;

DROP TRIGGER IF EXISTS quotations_approval_guard ON public.quotations;
CREATE TRIGGER quotations_approval_guard
  BEFORE UPDATE ON public.quotations
  FOR EACH ROW EXECUTE FUNCTION public.guard_quotation_approved_update();

REVOKE UPDATE ON public.quotations FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.guard_quotation_approved_update() FROM PUBLIC,anon,authenticated,service_role;

UPDATE public.record_change_action_registry
SET is_active=true
WHERE scope_kind='business' AND domain_code='quotations'
  AND action_code='quotation_edit' AND operation='edit'
  AND handler_key='commerce.quotation.edit' AND permission_key='sales.edit';

DO $verify$
BEGIN
  IF (SELECT count(*) FROM public.record_change_action_registry
      WHERE scope_kind='business' AND domain_code='quotations' AND is_active)<>1
     OR (SELECT count(*) FROM pg_trigger
         WHERE tgrelid='public.quotations'::regclass
           AND tgname='quotations_approval_guard' AND NOT tgisinternal)<>1 THEN
    RAISE EXCEPTION 'Quotation approval activation or database guard verification failed';
  END IF;
END;
$verify$;

COMMENT ON FUNCTION public.guard_quotation_approved_update() IS
  'Blocks direct quotation updates; approved edits and the dedicated conversion transition use separate private capabilities.';

COMMIT;
