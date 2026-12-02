-- 0154: fail closed for evidence reads without a domain resolver and require active rental membership.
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
    -- Fail closed for domains without an explicit snapshot-read resolver.
    -- A future adapter must register its own source-domain read policy.
    RETURN false;
  ELSIF req.scope_kind='rental_workspace' THEN
    IF NOT rental_private.is_member(req.workspace_id) THEN RETURN false; END IF;
    RETURN req.requested_by=auth.uid()
      OR rental_private.has_role(req.workspace_id,'accountant');
  END IF;
  RETURN false;
END;
$fn$;


REVOKE ALL ON FUNCTION public.can_read_record_change_request(uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.can_read_record_change_request(uuid) TO authenticated;
