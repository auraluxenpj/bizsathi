-- Isolated disposable PostgreSQL only. Definition and privilege assertions for quotation approval.
BEGIN;
DO $test$
DECLARE
  action_count integer;
  trigger_count integer;
  save_def text;
  request_def text;
  guard_def text;
  execute_def text;
  convert_def text;
BEGIN
  SELECT count(*) INTO action_count
  FROM public.record_change_action_registry
  WHERE scope_kind='business' AND domain_code='quotations'
    AND action_code='quotation_edit' AND operation='edit' AND NOT is_active;
  ASSERT action_count=1,'Quotation edit action is registered but inactive until release gates pass';
  ASSERT NOT has_table_privilege('authenticated','public.quotations','UPDATE'),
    'Authenticated clients cannot directly update quotation rows';
  ASSERT has_function_privilege('authenticated','public.request_quotation_record_change(uuid,uuid,jsonb,text,text)','EXECUTE'),
    'Authenticated clients can submit a typed quotation approval request';
  ASSERT has_function_privilege('authenticated','public.execute_quotation_record_change(uuid,text)','EXECUTE'),
    'Authenticated clients can call the typed execution RPC';
  ASSERT NOT has_function_privilege('anon','public.execute_quotation_record_change(uuid,text)','EXECUTE'),
    'Anonymous callers cannot execute approved quotation edits';
  ASSERT has_function_privilege('authenticated','public.list_quotation_record_change_requests(uuid)','EXECUTE'),
    'Authenticated users can read only through the scoped quotation inbox RPC';
  SELECT count(*) INTO trigger_count FROM pg_trigger
  WHERE tgrelid='public.quotations'::regclass AND tgname='quotations_approval_guard' AND NOT tgisinternal;
  ASSERT trigger_count=1,'Quotation UPDATE has a final database capability guard';
  SELECT pg_get_functiondef('public.request_quotation_record_change(uuid,uuid,jsonb,text,text)'::regprocedure) INTO request_def;
  SELECT pg_get_functiondef('public.save_quotation(jsonb)'::regprocedure) INTO save_def;
  SELECT pg_get_functiondef('public.guard_quotation_approved_update()'::regprocedure) INTO guard_def;
  SELECT pg_get_functiondef('public.execute_quotation_record_change(uuid,text)'::regprocedure) INTO execute_def;
  SELECT pg_get_functiondef('public.convert_quotation(uuid,uuid,uuid,date)'::regprocedure) INTO convert_def;
  ASSERT position('ON CONFLICT(id) DO UPDATE' IN save_def)>0,
    'The existing validated quotation upsert remains the typed write engine';
  ASSERT position('sizeBreakdown' IN request_def)>0,
    'Direct RPC proposals validate nested size allocations and field allowlists';
  ASSERT position('permission_key<>'+'sales.edit' IN execute_def)>0,
    'Execution is bound to the registered sales.edit permission';
  ASSERT position('quotation_change_execution_context' IN guard_def)>0,
    'Quotation updates require a private transaction-bound capability';
  ASSERT position('approved_edit' IN execute_def)>0 AND position('save_quotation' IN execute_def)>0,
    'Approved edit execution uses the existing quotation validation function';
  ASSERT position('conversion' IN convert_def)>0,
    'The existing quotation-to-sale conversion has a separate capability path';
  ASSERT position('status=''converted''' IN convert_def)>0,
    'Quotation conversion continues to set the immutable converted state';
  RAISE NOTICE 'QUOTATION_RECORD_CHANGE_ADAPTER_DEFINITION_TESTS_PASSED';
END;
$test$;
ROLLBACK;
