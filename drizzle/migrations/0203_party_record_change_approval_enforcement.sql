-- 0203: enforce approval-only changes for customer and supplier records.
-- The typed party adapter and all in-app writers are now routed through requests.
BEGIN;

CREATE OR REPLACE FUNCTION public.guard_party_approved_change()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=''
AS $function$
DECLARE capability_request_id uuid;
BEGIN
  IF NEW.id IS DISTINCT FROM OLD.id
     OR NEW.business_id IS DISTINCT FROM OLD.business_id
     OR NEW.kind IS DISTINCT FROM OLD.kind
     OR NEW.created_at IS DISTINCT FROM OLD.created_at THEN
    RAISE EXCEPTION 'Party identity, tenant, type and creation history are immutable';
  END IF;

  SELECT c.request_id INTO capability_request_id
  FROM record_change_private.party_change_execution_context c
  WHERE c.backend_pid=pg_backend_pid()
    AND c.transaction_id=txid_current()
    AND c.party_id=OLD.id
    AND c.actor_id=auth.uid();
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Existing party records can only be changed through an approved request'
      USING ERRCODE='42501';
  END IF;
  IF NOT EXISTS (
    SELECT 1
    FROM public.record_change_requests r
    JOIN public.record_change_decisions d ON d.request_id=r.id AND d.decision='approved'
    WHERE r.id=capability_request_id AND r.scope_kind='business'
      AND r.business_id=OLD.business_id AND r.source_record_id=OLD.id
      AND d.actor_id=auth.uid()
  ) THEN
    RAISE EXCEPTION 'Existing party records can only be changed through an approved request'
      USING ERRCODE='42501';
  END IF;

  IF (to_jsonb(NEW)-'name'-'phone'-'email'-'address'-'pan_vat_number'-'category'
      -'credit_limit'-'is_active'-'updated_at')
     IS DISTINCT FROM
     (to_jsonb(OLD)-'name'-'phone'-'email'-'address'-'pan_vat_number'-'category'
      -'credit_limit'-'is_active'-'updated_at') THEN
    RAISE EXCEPTION 'Party fields outside the approved adapter are immutable';
  END IF;
  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS parties_approval_guard ON public.parties;
CREATE TRIGGER parties_approval_guard
  BEFORE UPDATE ON public.parties
  FOR EACH ROW EXECUTE FUNCTION public.guard_party_approved_change();

REVOKE UPDATE ON public.parties FROM PUBLIC,anon,authenticated;
REVOKE DELETE ON public.parties FROM PUBLIC,anon,authenticated;
DROP POLICY IF EXISTS parties_edit ON public.parties;
REVOKE ALL ON FUNCTION public.guard_party_approved_change() FROM PUBLIC,anon,authenticated,service_role;

DO $activate$
DECLARE action_count integer;
BEGIN
  SELECT count(*) INTO action_count
  FROM public.record_change_action_registry
  WHERE scope_kind='business' AND domain_code='parties'
    AND (
      (action_code='customer_edit' AND operation='edit' AND handler_key='parties.customer.edit' AND permission_key='customers.edit')
      OR (action_code='customer_delete' AND operation='delete' AND handler_key='parties.customer.deactivate' AND permission_key='customers.delete')
      OR (action_code='customer_credit_limit_edit' AND operation='edit' AND handler_key='parties.customer.credit_limit' AND permission_key='customers.edit')
      OR (action_code='supplier_edit' AND operation='edit' AND handler_key='parties.supplier.edit' AND permission_key='suppliers.edit')
      OR (action_code='supplier_delete' AND operation='delete' AND handler_key='parties.supplier.deactivate' AND permission_key='suppliers.delete')
    );
  IF action_count<>5 THEN
    RAISE EXCEPTION 'Expected five tracked party approval handlers before activation; found %',action_count;
  END IF;
  UPDATE public.record_change_action_registry
  SET is_active=true
  WHERE scope_kind='business' AND domain_code='parties';
  IF (SELECT count(*) FROM public.record_change_action_registry
      WHERE scope_kind='business' AND domain_code='parties' AND is_active)<>5 THEN
    RAISE EXCEPTION 'Party approval activation did not enable exactly five handlers';
  END IF;
END;
$activate$;

COMMENT ON FUNCTION public.guard_party_approved_change() IS
  'Blocks direct party mutation; only the typed approved record-change executor may update allowlisted fields.';
COMMIT;
