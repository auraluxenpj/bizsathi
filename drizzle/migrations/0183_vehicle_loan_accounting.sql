-- 0183: controlled vehicle-loan disbursement and EMI ledger posting.
-- Supports both lender-to-business-account and lender-direct-to-seller disbursements.
-- All posting is accountant-authorized, business/branch scoped, idempotent and immutable.

ALTER TABLE public.commerce_journal_entries
  DROP CONSTRAINT commerce_journal_entries_account_code_check;
ALTER TABLE public.commerce_journal_entries
  ADD CONSTRAINT commerce_journal_entries_account_code_check CHECK (account_code = ANY (ARRAY[
    'capital','cash','bank','wallet','receivable','payable','sales','purchases','vat_output','vat_input','counter_clearing',
    'income_commission','income_interest','income_other',
    'expense_rent','expense_utilities','expense_operating','expense_salaries','expense_transport','expense_marketing','expense_supplies','expense_repairs','expense_professional',
    'vehicle_asset','vehicle_loan_liability','expense_interest'
  ]::text[]));

-- Extend the source guard without weakening existing voucher identity checks.
CREATE OR REPLACE FUNCTION public.guard_voucher_journal() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE v public.accounting_vouchers;
BEGIN
 SELECT * INTO v FROM public.accounting_vouchers WHERE id=NEW.source_id;
 IF NEW.source_type='voucher' THEN
  IF v.id IS NULL OR v.business_id<>NEW.business_id OR v.branch_id<>NEW.branch_id OR v.period_id<>NEW.period_id OR v.voucher_date<>NEW.entry_date OR v.actor_id<>NEW.actor_id
   OR NEW.account_code NOT IN ('cash','capital','bank','wallet','income_commission','income_interest','income_other','expense_rent','expense_utilities','expense_operating','expense_salaries','expense_transport','expense_marketing','expense_supplies','expense_repairs','expense_professional','vehicle_asset','vehicle_loan_liability','expense_interest')
   OR (NEW.account_code LIKE 'income_%' AND v.kind NOT IN ('other_income','reversal')) THEN RAISE EXCEPTION 'Invalid voucher journal source';END IF;
 ELSIF v.id IS NOT NULL THEN RAISE EXCEPTION 'Reserved voucher source identifier';END IF;
 IF NEW.debit::text IN ('NaN','Infinity','-Infinity') OR NEW.credit::text IN ('NaN','Infinity','-Infinity') THEN RAISE EXCEPTION 'Finite amounts required';END IF;
 RETURN NEW;
END $$;

ALTER TABLE public.vehicle_loans
  ADD COLUMN disbursement_method text CHECK (disbursement_method IN ('business_account','direct_to_seller')),
  ADD COLUMN disbursement_account_id uuid REFERENCES public.payment_accounts(id) ON DELETE RESTRICT,
  ADD COLUMN disbursement_voucher_id uuid REFERENCES public.accounting_vouchers(id) ON DELETE RESTRICT,
  ADD COLUMN disbursement_posted_at timestamptz,
  ADD CONSTRAINT vehicle_loan_disbursement_account_check
    CHECK ((disbursement_method='business_account' AND disbursement_account_id IS NOT NULL)
        OR (disbursement_method='direct_to_seller' AND disbursement_account_id IS NULL)
        OR (disbursement_method IS NULL AND disbursement_account_id IS NULL));

CREATE TABLE public.vehicle_loan_accounting_links (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id uuid NOT NULL REFERENCES public.businesses(id) ON DELETE RESTRICT,
  source_kind text NOT NULL CHECK (source_kind IN ('disbursement','emi')),
  source_id uuid NOT NULL,
  voucher_id uuid NOT NULL,
  payment_account_id uuid REFERENCES public.payment_accounts(id) ON DELETE RESTRICT,
  created_by uuid NOT NULL REFERENCES public.profiles(id) ON DELETE RESTRICT,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (business_id,source_kind,source_id),
  UNIQUE (business_id,voucher_id),
  FOREIGN KEY (business_id,voucher_id) REFERENCES public.accounting_vouchers(business_id,id) ON DELETE RESTRICT
);
ALTER TABLE public.vehicle_loan_accounting_links ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.vehicle_loan_accounting_links FROM PUBLIC,anon,authenticated;
GRANT SELECT ON public.vehicle_loan_accounting_links TO authenticated;
CREATE POLICY vehicle_loan_accounting_links_read ON public.vehicle_loan_accounting_links
  FOR SELECT TO authenticated USING (public.has_permission(business_id,'expenses.view'));
CREATE TRIGGER vehicle_loan_accounting_links_audit AFTER INSERT ON public.vehicle_loan_accounting_links
  FOR EACH ROW EXECUTE FUNCTION public.audit_row();

CREATE OR REPLACE FUNCTION public.post_vehicle_loan_disbursement(
  _business_id uuid, _loan_id uuid
) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE l public.vehicle_loans; v public.vehicle_records; p public.financial_periods;
  a public.payment_accounts; existing uuid; vid uuid; req jsonb; lines jsonb; ref text; reason text;
BEGIN
 IF auth.uid() IS NULL OR NOT public.has_business_role(_business_id,'accountant') THEN
   RAISE EXCEPTION 'Accountant authority required' USING ERRCODE='42501';
 END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(_business_id::text||':loan:'||_loan_id::text,0));
 SELECT * INTO l FROM public.vehicle_loans WHERE business_id=_business_id AND id=_loan_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Vehicle loan not found'; END IF;
 SELECT * INTO v FROM public.vehicle_records WHERE business_id=_business_id AND id=l.vehicle_id;
 IF NOT FOUND OR NOT public.can_access_branch(_business_id,v.branch_id) THEN RAISE EXCEPTION 'Vehicle branch access denied' USING ERRCODE='42501'; END IF;
 SELECT voucher_id INTO existing FROM public.vehicle_loan_accounting_links
  WHERE business_id=_business_id AND source_kind='disbursement' AND source_id=_loan_id;
 IF FOUND THEN RETURN existing; END IF;
 IF l.disbursement_method IS NULL THEN RAISE EXCEPTION 'Set how the lender disbursed the loan before posting'; END IF;
 SELECT * INTO p FROM public.financial_periods WHERE business_id=_business_id AND status='open'
  AND l.start_date BETWEEN start_date AND end_date ORDER BY start_date DESC LIMIT 1;
 IF NOT FOUND THEN RAISE EXCEPTION 'An open financial period covering the loan start date is required'; END IF;
 IF l.disbursement_method='business_account' THEN
   SELECT * INTO a FROM public.payment_accounts WHERE business_id=_business_id AND id=l.disbursement_account_id AND is_active;
   IF NOT FOUND OR a.branch_id IS DISTINCT FROM v.branch_id OR NOT public.can_access_branch(_business_id,a.branch_id) OR a.kind NOT IN ('bank','wallet','cash') THEN RAISE EXCEPTION 'Select an active Bank, Wallet or Cash account in the vehicle branch'; END IF;
   lines:=jsonb_build_array(
     jsonb_build_object('account',a.kind,'debit',l.principal::text,'credit','0'),
     jsonb_build_object('account','vehicle_loan_liability','debit','0','credit',l.principal::text));
 ELSE
   lines:=jsonb_build_array(
     jsonb_build_object('account','vehicle_asset','debit',l.principal::text,'credit','0'),
     jsonb_build_object('account','vehicle_loan_liability','debit','0','credit',l.principal::text));
 END IF;
 ref:='VEH-DISB-'||replace(l.id::text,'-','');
 reason:=left('Vehicle loan disbursement · '||v.registration_number||' · '||l.lender,2000);
 req:=jsonb_build_object('businessId',_business_id,'loanId',_loan_id,'method',l.disbursement_method,'accountId',l.disbursement_account_id,'amount',l.principal);
 vid:=gen_random_uuid();
 INSERT INTO public.accounting_vouchers(id,business_id,branch_id,period_id,request_id,kind,voucher_date,reference,reason,actor_id,request)
 VALUES(vid,_business_id,v.branch_id,p.id,gen_random_uuid(),'journal',l.start_date,ref,reason,auth.uid(),req);
 IF l.disbursement_method='business_account' THEN
   PERFORM public.commerce_journal(_business_id,v.branch_id,p.id,vid,'voucher',l.start_date,a.kind,l.principal,0);
 ELSE
   PERFORM public.commerce_journal(_business_id,v.branch_id,p.id,vid,'voucher',l.start_date,'vehicle_asset',l.principal,0);
 END IF;
 PERFORM public.commerce_journal(_business_id,v.branch_id,p.id,vid,'voucher',l.start_date,'vehicle_loan_liability',0,l.principal);
 IF l.disbursement_method='business_account' THEN
   INSERT INTO public.account_movements(business_id,account_id,amount,source_type,source_id,entry_date,memo)
   VALUES(_business_id,a.id,l.principal,'voucher',vid,l.start_date,'Vehicle loan disbursement');
 END IF;
 INSERT INTO public.vehicle_loan_accounting_links(business_id,source_kind,source_id,voucher_id,payment_account_id,created_by)
 VALUES(_business_id,'disbursement',_loan_id,vid,l.disbursement_account_id,auth.uid());
 UPDATE public.vehicle_loans SET disbursement_voucher_id=vid,disbursement_posted_at=now()
  WHERE business_id=_business_id AND id=_loan_id;
 RETURN vid;
END $$;
REVOKE ALL ON FUNCTION public.post_vehicle_loan_disbursement(uuid,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.post_vehicle_loan_disbursement(uuid,uuid) TO authenticated;

CREATE OR REPLACE FUNCTION public.post_vehicle_loan_emi_voucher(
  _business_id uuid, _payment_id uuid, _account_id uuid
) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE pay public.vehicle_loan_payments; l public.vehicle_loans; v public.vehicle_records;
  a public.payment_accounts; p public.financial_periods; existing uuid; vid uuid;
  principal_paid numeric; req jsonb;
BEGIN
 IF auth.uid() IS NULL OR NOT public.has_business_role(_business_id,'accountant') THEN
   RAISE EXCEPTION 'Accountant authority required' USING ERRCODE='42501';
 END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(_business_id::text||':emi:'||_payment_id::text,0));
 SELECT * INTO pay FROM public.vehicle_loan_payments WHERE business_id=_business_id AND id=_payment_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Vehicle EMI payment not found'; END IF;
 SELECT * INTO l FROM public.vehicle_loans WHERE business_id=_business_id AND id=pay.loan_id FOR UPDATE;
 SELECT * INTO v FROM public.vehicle_records WHERE business_id=_business_id AND id=l.vehicle_id;
 IF NOT FOUND OR NOT public.can_access_branch(_business_id,v.branch_id) THEN RAISE EXCEPTION 'Vehicle branch access denied' USING ERRCODE='42501'; END IF;
 SELECT voucher_id INTO existing FROM public.vehicle_loan_accounting_links
  WHERE business_id=_business_id AND source_kind='emi' AND source_id=_payment_id;
 IF FOUND THEN
   IF EXISTS(SELECT 1 FROM public.account_movements WHERE business_id=_business_id AND source_type='voucher' AND source_id=existing AND account_id=_account_id) THEN RETURN existing; END IF;
   RAISE EXCEPTION 'This EMI has already been posted to a different payment account';
 END IF;
 IF l.disbursement_voucher_id IS NULL THEN RAISE EXCEPTION 'Post the vehicle loan disbursement before posting EMI payments'; END IF;
 IF pay.principal_component IS NULL OR pay.interest_component IS NULL
   OR round(pay.principal_component+pay.interest_component,2)<>round(pay.amount,2)
   THEN RAISE EXCEPTION 'Enter both principal and interest components; their sum must equal the EMI amount'; END IF;
 SELECT * INTO a FROM public.payment_accounts WHERE business_id=_business_id AND id=_account_id AND is_active;
 IF NOT FOUND OR a.branch_id IS DISTINCT FROM v.branch_id OR NOT public.can_access_branch(_business_id,a.branch_id) OR a.kind NOT IN ('bank','wallet','cash') THEN RAISE EXCEPTION 'Select an active Bank, Wallet or Cash account in the vehicle branch'; END IF;
 SELECT coalesce(sum(principal_component),0) INTO principal_paid FROM public.vehicle_loan_payments
  WHERE business_id=_business_id AND loan_id=l.id AND id<>_payment_id
    AND id IN (SELECT source_id FROM public.vehicle_loan_accounting_links WHERE business_id=_business_id AND source_kind='emi');
 IF pay.principal_component>l.principal-principal_paid THEN RAISE EXCEPTION 'Principal component exceeds the outstanding loan balance'; END IF;
 SELECT * INTO p FROM public.financial_periods WHERE business_id=_business_id AND status='open'
  AND pay.payment_date BETWEEN start_date AND end_date ORDER BY start_date DESC LIMIT 1;
 IF NOT FOUND THEN RAISE EXCEPTION 'An open financial period covering the EMI date is required'; END IF;
 vid:=gen_random_uuid();
 req:=jsonb_build_object('businessId',_business_id,'paymentId',_payment_id,'loanId',l.id,'accountId',_account_id,
   'amount',pay.amount,'principal',pay.principal_component,'interest',pay.interest_component);
 INSERT INTO public.accounting_vouchers(id,business_id,branch_id,period_id,request_id,kind,voucher_date,reference,reason,actor_id,request)
 VALUES(vid,_business_id,v.branch_id,p.id,gen_random_uuid(),'journal',pay.payment_date,
   'VEH-EMI-'||replace(pay.id::text,'-',''),
   left('Vehicle loan EMI · '||v.registration_number||' · '||l.lender,2000),auth.uid(),req);
 IF pay.principal_component>0 THEN
   PERFORM public.commerce_journal(_business_id,v.branch_id,p.id,vid,'voucher',pay.payment_date,'vehicle_loan_liability',pay.principal_component,0);
 END IF;
 IF pay.interest_component>0 THEN
   PERFORM public.commerce_journal(_business_id,v.branch_id,p.id,vid,'voucher',pay.payment_date,'expense_interest',pay.interest_component,0);
 END IF;
 PERFORM public.commerce_journal(_business_id,v.branch_id,p.id,vid,'voucher',pay.payment_date,a.kind,0,pay.amount);
 INSERT INTO public.account_movements(business_id,account_id,amount,source_type,source_id,entry_date,memo)
 VALUES(_business_id,_account_id,-pay.amount,'voucher',vid,pay.payment_date,'Vehicle loan EMI');
 INSERT INTO public.vehicle_loan_accounting_links(business_id,source_kind,source_id,voucher_id,payment_account_id,created_by)
 VALUES(_business_id,'emi',_payment_id,vid,_account_id,auth.uid());
 RETURN vid;
END $$;
REVOKE ALL ON FUNCTION public.post_vehicle_loan_emi_voucher(uuid,uuid,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.post_vehicle_loan_emi_voucher(uuid,uuid,uuid) TO authenticated;

COMMENT ON TABLE public.vehicle_loan_accounting_links IS
 'Links vehicle loan disbursement and EMI vouchers to source records. Disbursement supports bank/cash receipt or lender-direct seller settlement; EMI debits loan liability and interest expense and credits the selected payment account. Corrections use voucher reversal.';
