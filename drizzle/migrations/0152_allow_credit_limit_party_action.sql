-- 0152: allow the dedicated customer credit-limit edit action through the party source guard.
CREATE OR REPLACE FUNCTION public.guard_party_record_change_request_insert()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $fn$
DECLARE
  action_row public.record_change_action_registry%ROWTYPE;
  party_kind text;
  expected_action text;
BEGIN
  SELECT * INTO action_row FROM public.record_change_action_registry WHERE id=NEW.action_id;
  IF NOT FOUND OR action_row.domain_code<>'parties' THEN RETURN NEW; END IF;

  SELECT kind INTO party_kind FROM public.parties
  WHERE id=NEW.source_record_id AND business_id=NEW.business_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Party source record is outside this business' USING ERRCODE='42501';
  END IF;

  IF party_kind='customer' THEN
    expected_action := 'customer_'||NEW.operation;
    IF NOT public.has_permission(NEW.business_id,'customers.view') THEN
      RAISE EXCEPTION 'Customer view permission is required to request a contact change' USING ERRCODE='42501';
    END IF;
  ELSIF party_kind='supplier' THEN
    expected_action := 'supplier_'||NEW.operation;
    IF NOT public.has_permission(NEW.business_id,'suppliers.view') THEN
      RAISE EXCEPTION 'Supplier view permission is required to request a contact change' USING ERRCODE='42501';
    END IF;
  ELSE
    RAISE EXCEPTION 'Unsupported party kind';
  END IF;

  IF action_row.action_code<>expected_action AND NOT (
    party_kind='customer' AND NEW.operation='edit'
    AND NEW.proposed_snapshot ? 'credit_limit'
    AND action_row.action_code='customer_credit_limit_edit'
  ) THEN
    RAISE EXCEPTION 'Party action does not match the source record kind' USING ERRCODE='42501';
  END IF;
  RETURN NEW;
END;
$fn$;

