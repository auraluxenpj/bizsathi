-- 0145: authenticated, database-enforced decision endpoint for the universal approval ledger.
-- Direct table writes remain revoked. This narrowly scoped RPC appends a decision;
-- the immutable table trigger remains the authority for separation of duties and scope.
CREATE OR REPLACE FUNCTION public.decide_record_change_request(
  _request_id uuid,
  _decision text,
  _decision_reason text
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $fn$
DECLARE
  decision_id uuid;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication is required' USING ERRCODE='42501';
  END IF;
  IF _decision NOT IN ('approved','rejected','withdrawn') THEN
    RAISE EXCEPTION 'Unsupported record-change decision';
  END IF;
  IF _decision_reason IS NULL OR char_length(btrim(_decision_reason)) NOT BETWEEN 3 AND 1000 THEN
    RAISE EXCEPTION 'A decision reason between 3 and 1000 characters is required';
  END IF;

  -- Serialize final decisions for this request. The partial unique index remains
  -- the final race-safe guard if another writer bypasses this RPC in trusted code.
  PERFORM 1
  FROM public.record_change_requests
  WHERE id=_request_id
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Record-change request not found';
  END IF;

  INSERT INTO public.record_change_decisions(
    request_id,decision,decision_reason,actor_id
  )
  VALUES(_request_id,_decision,btrim(_decision_reason),auth.uid())
  RETURNING id INTO decision_id;

  RETURN decision_id;
END;
$fn$;

REVOKE ALL ON FUNCTION public.decide_record_change_request(uuid,text,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.decide_record_change_request(uuid,text,text) TO authenticated;

COMMENT ON FUNCTION public.decide_record_change_request(uuid,text,text) IS
  'Authenticated append-only decision endpoint. The decision trigger enforces tenant scope, requester/approver separation and authority rank.';
