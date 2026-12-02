-- Controlled Other Income vouchers. Existing financial records are not rewritten.
ALTER TABLE public.commerce_journal_entries DROP CONSTRAINT commerce_journal_entries_account_code_check;
ALTER TABLE public.commerce_journal_entries ADD CONSTRAINT commerce_journal_entries_account_code_check
 CHECK (account_code = ANY (ARRAY[
 'capital','cash','bank','wallet','receivable','payable','sales','purchases','vat_output','vat_input','counter_clearing',
 'income_commission','income_interest','income_other',
 'expense_rent','expense_utilities','expense_operating','expense_salaries','expense_transport','expense_marketing','expense_supplies','expense_repairs','expense_professional'
 ]::text[]));

ALTER TABLE public.accounting_vouchers DROP CONSTRAINT accounting_vouchers_kind_check;
ALTER TABLE public.accounting_vouchers ADD CONSTRAINT accounting_vouchers_kind_check
 CHECK (kind = ANY (ARRAY['journal','expense','other_income','reversal']::text[]));

CREATE OR REPLACE FUNCTION public.guard_voucher_journal() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE v public.accounting_vouchers;
BEGIN
 SELECT * INTO v FROM public.accounting_vouchers WHERE id=NEW.source_id;
 IF NEW.source_type='voucher' THEN
  IF v.id IS NULL OR v.business_id<>NEW.business_id OR v.branch_id<>NEW.branch_id OR v.period_id<>NEW.period_id OR v.voucher_date<>NEW.entry_date OR v.actor_id<>NEW.actor_id
   OR NEW.account_code NOT IN ('cash','capital','bank','wallet','income_commission','income_interest','income_other','expense_rent','expense_utilities','expense_operating','expense_salaries','expense_transport','expense_marketing','expense_supplies','expense_repairs','expense_professional')
   OR (NEW.account_code LIKE 'income_%' AND v.kind NOT IN ('other_income','reversal')) THEN RAISE EXCEPTION 'Invalid voucher journal source';END IF;
 ELSIF v.id IS NOT NULL THEN RAISE EXCEPTION 'Reserved voucher source identifier';END IF;
 IF NEW.debit::text IN ('NaN','Infinity','-Infinity') OR NEW.credit::text IN ('NaN','Infinity','-Infinity') THEN RAISE EXCEPTION 'Finite amounts required';END IF;
 RETURN NEW;
END $$;

CREATE OR REPLACE FUNCTION public.post_accounting_voucher_internal(_request jsonb,_allow_other_income boolean) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE
 b uuid:=(_request->>'businessId')::uuid;br uuid:=(_request->>'branchId')::uuid;per uuid:=(_request->>'periodId')::uuid;
 reqid uuid:=(_request->>'id')::uuid;dt date:=(_request->>'date')::date;k text:=_request->>'kind';
 v public.accounting_vouchers;orig public.accounting_vouchers;vid uuid;r jsonb;ac text;d numeric;c numeric;
 td numeric:=0;tc numeric:=0;tag public.account_movements;
BEGIN
 IF auth.uid() IS NULL OR b IS NULL OR br IS NULL OR per IS NULL OR reqid IS NULL OR dt IS NULL OR k IS NULL
  OR k NOT IN ('journal','expense','other_income','reversal')
  OR NOT public.has_business_role(b,CASE WHEN k='reversal' THEN 'admin' ELSE 'accountant' END)
  OR NOT public.can_access_branch(b,br) THEN RAISE EXCEPTION 'Voucher access denied';END IF;
 IF jsonb_typeof(_request) IS DISTINCT FROM 'object'
  OR EXISTS(SELECT 1 FROM jsonb_object_keys(_request) key WHERE key NOT IN ('id','businessId','branchId','periodId','date','reference','reason','kind','lines','reversesId'))
  OR (k='reversal' AND _request ? 'lines') THEN RAISE EXCEPTION 'Unexpected voucher fields';END IF;
 IF k='other_income' AND NOT _allow_other_income THEN RAISE EXCEPTION 'Use the verified cash, bank or wallet account to post other income';END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(b::text,0));
 SELECT * INTO v FROM public.accounting_vouchers WHERE business_id=b AND request_id=reqid;
 IF FOUND THEN IF v.actor_id=auth.uid() AND v.request=_request THEN RETURN v.id;END IF;RAISE EXCEPTION 'Request identifier conflict';END IF;
 IF COALESCE(length(btrim(_request->>'reference')),0) NOT BETWEEN 1 AND 200 OR COALESCE(length(btrim(_request->>'reason')),0) NOT BETWEEN 1 AND 2000 THEN RAISE EXCEPTION 'Reference and reason required';END IF;
 PERFORM public.commerce_open_period(b,per,dt);
 IF k='reversal' THEN
  SELECT * INTO orig FROM public.accounting_vouchers WHERE business_id=b AND id=(_request->>'reversesId')::uuid AND branch_id=br FOR UPDATE;
  IF NOT FOUND OR orig.kind='reversal' OR dt<orig.voucher_date OR EXISTS(SELECT 1 FROM public.accounting_vouchers WHERE reverses_id=orig.id) THEN RAISE EXCEPTION 'Voucher cannot be reversed';END IF;
 ELSE
  IF _request ? 'reversesId' OR jsonb_typeof(_request->'lines') IS DISTINCT FROM 'array' OR jsonb_array_length(_request->'lines') NOT BETWEEN 2 AND 50 THEN RAISE EXCEPTION 'Use 2 to 50 lines';END IF;
  FOR r IN SELECT value FROM jsonb_array_elements(_request->'lines') LOOP
   IF jsonb_typeof(r) IS DISTINCT FROM 'object' OR EXISTS(SELECT 1 FROM jsonb_object_keys(r) key WHERE key NOT IN ('account','debit','credit')) THEN RAISE EXCEPTION 'Unexpected line fields';END IF;
   ac:=r->>'account';d:=(r->>'debit')::numeric;c:=(r->>'credit')::numeric;
   IF ac IS NULL OR ac NOT IN ('cash','capital','bank','wallet','income_commission','income_interest','income_other','expense_rent','expense_utilities','expense_operating','expense_salaries','expense_transport','expense_marketing','expense_supplies','expense_repairs','expense_professional')
    OR d IS NULL OR c IS NULL OR d::text IN ('NaN','Infinity','-Infinity') OR c::text IN ('NaN','Infinity','-Infinity')
    OR d<0 OR c<0 OR d>=10000000000000000 OR c>=10000000000000000 OR d<>round(d,2) OR c<>round(c,2)
    OR NOT ((d>0 AND c=0) OR (c>0 AND d=0)) THEN RAISE EXCEPTION 'Invalid voucher line';END IF;
   IF k='journal' AND ac LIKE 'income_%' THEN RAISE EXCEPTION 'Use a classified Other Income voucher';END IF;
   IF k='expense' AND NOT ((ac LIKE 'expense_%' AND d>0) OR (ac IN ('bank','wallet','cash') AND c>0)) THEN RAISE EXCEPTION 'Expense must debit an expense account and credit a payment account';END IF;
   IF k='other_income' AND NOT ((ac IN ('bank','wallet','cash') AND d>0) OR (ac LIKE 'income_%' AND c>0)) THEN RAISE EXCEPTION 'Other income must debit cash, bank or wallet and credit an income category';END IF;
   td:=td+d;tc:=tc+c;
  END LOOP;
  IF td<=0 OR td<>tc THEN RAISE EXCEPTION 'Voucher does not balance';END IF;
  IF k='other_income' AND (SELECT count(*) FROM jsonb_array_elements(_request->'lines') x WHERE x->>'account' IN ('bank','wallet','cash') AND (x->>'debit')::numeric>0)<>1 THEN RAISE EXCEPTION 'Other income requires exactly one cash, bank or wallet receipt line';END IF;
  IF k='other_income' AND (SELECT count(*) FROM jsonb_array_elements(_request->'lines') x WHERE x->>'account' LIKE 'income_%' AND (x->>'credit')::numeric>0)<>1 THEN RAISE EXCEPTION 'Choose exactly one income category';END IF;
 END IF;
 LOOP vid:=gen_random_uuid();EXIT WHEN NOT EXISTS(SELECT 1 FROM public.commerce_journal_entries WHERE source_id=vid) AND NOT EXISTS(SELECT 1 FROM public.accounting_vouchers WHERE id=vid);END LOOP;
 INSERT INTO public.accounting_vouchers(id,business_id,branch_id,period_id,request_id,kind,voucher_date,reference,reason,reverses_id,actor_id,request)
 VALUES(vid,b,br,per,reqid,k,dt,btrim(_request->>'reference'),btrim(_request->>'reason'),CASE WHEN k='reversal' THEN orig.id END,auth.uid(),_request);
 IF k='reversal' THEN
  INSERT INTO public.commerce_journal_entries(business_id,branch_id,period_id,source_id,source_type,entry_date,account_code,debit,credit,actor_id)
  SELECT b,br,per,vid,'voucher',dt,account_code,credit,debit,auth.uid() FROM public.commerce_journal_entries WHERE business_id=b AND source_id=orig.id AND source_type='voucher';
  IF NOT FOUND THEN RAISE EXCEPTION 'Original voucher lines missing';END IF;
  IF orig.kind='other_income' THEN
   SELECT * INTO tag FROM public.account_movements WHERE business_id=b AND source_type='voucher' AND source_id=orig.id FOR UPDATE;
   IF NOT FOUND OR tag.amount<=0 OR (SELECT count(*) FROM public.account_movements WHERE business_id=b AND source_type='voucher' AND source_id=orig.id)<>1 THEN RAISE EXCEPTION 'Original income account evidence is missing or ambiguous';END IF;
   INSERT INTO public.account_movements(business_id,account_id,amount,source_type,source_id,entry_date,memo)
   VALUES(b,tag.account_id,-tag.amount,'voucher',vid,dt,'Reversal of other income');
  END IF;
 ELSE
  FOR r IN SELECT value FROM jsonb_array_elements(_request->'lines') LOOP
   PERFORM public.commerce_journal(b,br,per,vid,'voucher',dt,r->>'account',(r->>'debit')::numeric,(r->>'credit')::numeric);
  END LOOP;
 END IF;
 RETURN vid;
END $$;

CREATE OR REPLACE FUNCTION public.post_accounting_voucher(_request jsonb) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
BEGIN
 RETURN public.post_accounting_voucher_internal(_request,false);
END $$;
REVOKE ALL ON FUNCTION public.post_accounting_voucher_internal(jsonb,boolean) FROM PUBLIC,anon,authenticated;

CREATE OR REPLACE FUNCTION public.pa_tag_income(_business uuid,_voucher uuid,_account uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE a public.payment_accounts;v public.accounting_vouchers;amt numeric;code text;
BEGIN
 SELECT * INTO v FROM public.accounting_vouchers WHERE id=_voucher AND business_id=_business;
 IF NOT FOUND OR v.kind<>'other_income' THEN RAISE EXCEPTION 'Only Other Income vouchers can be tagged';END IF;
 a:=public.pa_load(_business,_account);
 SELECT account_code,debit INTO code,amt FROM public.commerce_journal_entries WHERE business_id=_business AND source_id=_voucher AND source_type='voucher' AND debit>0 AND account_code IN ('bank','wallet','cash');
 IF code IS NULL OR code IS DISTINCT FROM a.kind OR amt IS NULL OR amt<=0 OR
  (SELECT count(*) FROM public.commerce_journal_entries WHERE business_id=_business AND source_id=_voucher AND source_type='voucher' AND debit>0 AND account_code IN ('bank','wallet','cash'))<>1
 THEN RAISE EXCEPTION 'Received account does not match the cash, bank or wallet journal line';END IF;
 IF EXISTS(SELECT 1 FROM public.account_movements WHERE source_type='voucher' AND source_id=_voucher AND account_id<>_account) THEN RAISE EXCEPTION 'Income already assigned to another account';END IF;
 INSERT INTO public.account_movements(business_id,account_id,amount,source_type,source_id,entry_date,memo)
 VALUES(_business,_account,amt,'voucher',_voucher,v.voucher_date,'Other income') ON CONFLICT(account_id,source_type,source_id) DO NOTHING;
END $$;
REVOKE ALL ON FUNCTION public.pa_tag_income(uuid,uuid,uuid) FROM PUBLIC,anon,authenticated;

CREATE OR REPLACE FUNCTION public.post_accounting_voucher_with_account(_request jsonb,_account uuid) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE vid uuid;k text:=_request->>'kind';
BEGIN
 IF k='other_income' THEN
  vid:=public.post_accounting_voucher_internal(_request,true);
  PERFORM public.pa_tag_income((_request->>'businessId')::uuid,vid,_account);
 ELSIF k='expense' THEN
  vid:=public.post_accounting_voucher(_request);
  PERFORM public.pa_tag_expense((_request->>'businessId')::uuid,vid,_account);
 ELSE
  RAISE EXCEPTION 'Only expense and Other Income vouchers can be tagged to a named account';
 END IF;
 RETURN vid;
END $$;
COMMENT ON FUNCTION public.pa_tag_income(uuid,uuid,uuid) IS 'Atomically assigns a controlled Other Income voucher to the bank or wallet account evidenced by its debit journal line.';

REVOKE ALL ON FUNCTION public.post_accounting_voucher_with_account(jsonb,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.post_accounting_voucher_with_account(jsonb,uuid) TO authenticated;
