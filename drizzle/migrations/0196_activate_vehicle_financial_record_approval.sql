-- 0196: activate the six tested, unposted vehicle financial change handlers.
BEGIN;

DO $activate$
DECLARE action_count integer;
BEGIN
  SELECT count(*) INTO action_count
  FROM public.record_change_action_registry
  WHERE scope_kind='business' AND domain_code='vehicle_financials'
    AND (
      (action_code='activity_edit' AND operation='edit' AND handler_key='vehicles.financial.activity.edit' AND permission_key='expenses.edit')
      OR (action_code='activity_void' AND operation='delete' AND handler_key='vehicles.financial.activity.void' AND permission_key='expenses.edit')
      OR (action_code='loan_edit' AND operation='edit' AND handler_key='vehicles.financial.loan.edit' AND permission_key='expenses.edit')
      OR (action_code='loan_void' AND operation='delete' AND handler_key='vehicles.financial.loan.void' AND permission_key='expenses.edit')
      OR (action_code='emi_edit' AND operation='edit' AND handler_key='vehicles.financial.emi.edit' AND permission_key='expenses.edit')
      OR (action_code='emi_void' AND operation='delete' AND handler_key='vehicles.financial.emi.void' AND permission_key='expenses.edit')
    );
  IF action_count<>6 THEN
    RAISE EXCEPTION 'Expected exactly six validated vehicle financial approval handlers; found %',action_count;
  END IF;

  UPDATE public.record_change_action_registry
  SET is_active=true
  WHERE scope_kind='business' AND domain_code='vehicle_financials'
    AND action_code IN ('activity_edit','activity_void','loan_edit','loan_void','emi_edit','emi_void');

  IF (SELECT count(*) FROM public.record_change_action_registry
      WHERE scope_kind='business' AND domain_code='vehicle_financials'
        AND action_code IN ('activity_edit','activity_void','loan_edit','loan_void','emi_edit','emi_void')
        AND is_active)<>6 THEN
    RAISE EXCEPTION 'Vehicle financial approval activation did not enable all six handlers';
  END IF;
END;
$activate$;

COMMIT;
