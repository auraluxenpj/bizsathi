-- Restrict named-account tagging to the same accountant-level access used by
-- account balances, account creation, adjustments and transfers.
CREATE OR REPLACE FUNCTION public.post_commerce_document_with_accounts(_request jsonb, _accounts jsonb)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  doc uuid;
  m jsonb;
  b uuid := (_request->>'businessId')::uuid;
BEGIN
  IF auth.uid() IS NULL OR b IS NULL OR NOT public.has_business_role(b,'accountant') THEN
    RAISE EXCEPTION 'Account access denied' USING ERRCODE='42501';
  END IF;
  IF jsonb_typeof(_accounts) IS DISTINCT FROM 'array' OR jsonb_array_length(_accounts) > 20 THEN
    RAISE EXCEPTION 'Invalid account choices';
  END IF;
  doc := public.post_commerce_document(_request);
  FOR m IN SELECT value FROM jsonb_array_elements(_accounts) LOOP
    IF NOT EXISTS (
      SELECT 1 FROM public.commerce_payments
      WHERE id = (m->>'paymentId')::uuid AND document_id = doc AND business_id = b
    ) THEN
      RAISE EXCEPTION 'Payment does not belong to this document';
    END IF;
    PERFORM public.pa_tag_payment(b,(m->>'paymentId')::uuid,(m->>'accountId')::uuid);
  END LOOP;
  RETURN doc;
END
$$;

CREATE OR REPLACE FUNCTION public.post_commerce_payment_with_account(_request jsonb, _account uuid)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  b uuid := (_request->>'businessId')::uuid;
  pay uuid;
BEGIN
  IF auth.uid() IS NULL OR b IS NULL OR NOT public.has_business_role(b,'accountant') THEN
    RAISE EXCEPTION 'Account access denied' USING ERRCODE='42501';
  END IF;
  pay := public.post_commerce_payment(_request);
  PERFORM public.pa_tag_payment(b,pay,_account);
  RETURN pay;
END
$$;
