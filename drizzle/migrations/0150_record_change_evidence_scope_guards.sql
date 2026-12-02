-- 0150: enforce tenant-aware evidence reads and complete party request/review gates.
-- SECURITY DEFINER inbox functions and direct evidence-table reads must not leak
-- contact snapshots to members who lack the source party's view permission.
CREATE OR REPLACE FUNCTION public.can_read_record_change_request(_request_id uuid)
RETURNS boolean
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $fn$
DECLARE
  req public.record_change_requests%ROWTYPE;
  action_row public.record_change_action_registry%ROWTYPE;
  party_kind text;
  actor_rank smallint;
BEGIN
  IF auth.uid() IS NULL THEN RETURN false; END IF;
  SELECT * INTO req FROM public.record_change_requests WHERE id=_request_id;
  IF NOT FOUND THEN RETURN false; END IF;

  IF req.scope_kind='business' THEN
    actor_rank := COALESCE(public.business_role_rank(req.business_id,auth.uid()),0);
    IF actor_rank<=0
       OR (req.requested_by<>auth.uid() AND actor_rank<50)
       OR (req.branch_id IS NOT NULL AND NOT public.can_access_branch(req.business_id,req.branch_id)) THEN
      RETURN false;
    END IF;

    SELECT * INTO action_row FROM public.record_change_action_registry WHERE id=req.action_id;
    IF NOT FOUND THEN RETURN false; END IF;
    IF action_row.domain_code='parties' THEN
      SELECT kind INTO party_kind FROM public.parties
      WHERE id=req.source_record_id AND business_id=req.business_id;
      IF NOT FOUND THEN RETURN false; END IF;
      IF party_kind='customer' THEN
        RETURN public.has_permission(req.business_id,'customers.view');
      ELSIF party_kind='supplier' THEN
        RETURN public.has_permission(req.business_id,'suppliers.view');
      END IF;
      RETURN false;
    END IF;
    RETURN true;
  ELSIF req.scope_kind='rental_workspace' THEN
    RETURN req.requested_by=auth.uid()
      OR rental_private.has_role(req.workspace_id,'accountant');
  END IF;
  RETURN false;
END;
$fn$;

REVOKE ALL ON FUNCTION public.can_read_record_change_request(uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.can_read_record_change_request(uuid) TO authenticated;

DROP POLICY IF EXISTS record_change_requests_read ON public.record_change_requests;
CREATE POLICY record_change_requests_read ON public.record_change_requests
  FOR SELECT TO authenticated
  USING (public.can_read_record_change_request(id));

DROP POLICY IF EXISTS record_change_decisions_read ON public.record_change_decisions;
CREATE POLICY record_change_decisions_read ON public.record_change_decisions
  FOR SELECT TO authenticated
  USING (public.can_read_record_change_request(request_id));

DROP POLICY IF EXISTS record_change_executions_read ON public.record_change_executions;
CREATE POLICY record_change_executions_read ON public.record_change_executions
  FOR SELECT TO authenticated
  USING (public.can_read_record_change_request(request_id));

-- The common request guard checks the action's edit/delete permission. Party rows
-- also require the source kind-specific view permission because the request adapter
-- captures a source snapshot under SECURITY DEFINER.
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

  IF action_row.action_code<>expected_action THEN
    RAISE EXCEPTION 'Party action does not match the source record kind' USING ERRCODE='42501';
  END IF;
  RETURN NEW;
END;
$fn$;

DROP TRIGGER IF EXISTS record_change_party_request_source ON public.record_change_requests;
CREATE TRIGGER record_change_party_request_source
  BEFORE INSERT ON public.record_change_requests
  FOR EACH ROW EXECUTE FUNCTION public.guard_party_record_change_request_insert();

-- A deactivation changes is_active through the ordinary UPDATE trigger, which
-- requires customers.edit/suppliers.edit. Ensure the reviewer has both the
-- registered delete permission and the underlying edit permission before approval.
CREATE OR REPLACE FUNCTION public.guard_party_deactivation_decision_insert()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $fn$
DECLARE
  req public.record_change_requests%ROWTYPE;
  action_row public.record_change_action_registry%ROWTYPE;
  party_kind text;
BEGIN
  IF NEW.decision NOT IN ('approved','rejected') THEN RETURN NEW; END IF;
  SELECT * INTO req FROM public.record_change_requests WHERE id=NEW.request_id;
  IF NOT FOUND OR req.scope_kind<>'business' OR req.operation<>'delete' THEN RETURN NEW; END IF;
  SELECT * INTO action_row FROM public.record_change_action_registry WHERE id=req.action_id;
  IF NOT FOUND OR action_row.domain_code<>'parties' THEN RETURN NEW; END IF;

  SELECT kind INTO party_kind FROM public.parties
  WHERE id=req.source_record_id AND business_id=req.business_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Party source record no longer exists'; END IF;

  IF party_kind='customer' AND NOT public.has_permission(req.business_id,'customers.edit') THEN
    RAISE EXCEPTION 'Customer edit permission is also required to execute an approved deactivation' USING ERRCODE='42501';
  ELSIF party_kind='supplier' AND NOT public.has_permission(req.business_id,'suppliers.edit') THEN
    RAISE EXCEPTION 'Supplier edit permission is also required to execute an approved deactivation' USING ERRCODE='42501';
  END IF;
  RETURN NEW;
END;
$fn$;

DROP TRIGGER IF EXISTS record_change_party_deactivation_permission ON public.record_change_decisions;
CREATE TRIGGER record_change_party_deactivation_permission
  BEFORE INSERT ON public.record_change_decisions
  FOR EACH ROW EXECUTE FUNCTION public.guard_party_deactivation_decision_insert();

REVOKE ALL ON FUNCTION public.guard_party_record_change_request_insert() FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.guard_party_deactivation_decision_insert() FROM PUBLIC,anon,authenticated;

COMMENT ON FUNCTION public.can_read_record_change_request(uuid) IS
  'Central evidence read gate. Party request/decision/execution snapshots require the current customer/supplier view permission in the same business.';
