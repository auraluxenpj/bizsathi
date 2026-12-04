-- Isolated disposable PostgreSQL only. Vehicle financial corrections must use
-- immutable accounting voucher reversals; source records and original vouchers remain.
BEGIN;
DO $test$
DECLARE
  owner_id uuid:=gen_random_uuid();
  b uuid:='c0f0ed15-97e4-4859-ac8f-a2d4e81f5b01';
  br uuid; per uuid; bank_id uuid; vehicle_id uuid;
  expense_id uuid:=gen_random_uuid(); income_id uuid:=gen_random_uuid();
  loan_id uuid; emi_id uuid;
  expense_voucher uuid; income_voucher uuid; disbursement_voucher uuid; emi_voucher uuid;
  expense_reversal uuid; income_reversal uuid; disbursement_reversal uuid; emi_reversal uuid;
  denied boolean:=false;
BEGIN
  INSERT INTO auth.users(id,email,email_confirmed_at,raw_user_meta_data,created_at,updated_at)
  VALUES(owner_id,'vehicle-reversal+'||owner_id||'@example.invalid',now(),'{}',now(),now());
  INSERT INTO public.businesses(id,name,created_by) VALUES(b,'Vehicle Reversal Test',owner_id);
  INSERT INTO public.business_settings(business_id) VALUES(b);
  PERFORM public.seed_business_access_roles(b);
  INSERT INTO public.business_memberships(business_id,user_id,role_code,status)
  VALUES(b,owner_id,'admin','active');
  PERFORM set_config('request.jwt.claims',json_build_object('sub',owner_id,'role','authenticated')::text,true);
  INSERT INTO public.branches(business_id,code,name) VALUES(b,'MAIN','Main') RETURNING id INTO br;
  INSERT INTO public.financial_periods(business_id,name,start_date,end_date)
  VALUES(b,'Open','2026-01-01','2027-12-31') RETURNING id INTO per;
  INSERT INTO public.branch_memberships(business_id,branch_id,user_id,granted_by)
  VALUES(b,br,owner_id,owner_id);
  SET LOCAL ROLE authenticated;
  bank_id:=public.create_payment_account(b,br,per,gen_random_uuid(),'Vehicle Reversal Bank','bank',0,'2026-10-27');
  INSERT INTO public.vehicle_records(business_id,branch_id,registration_number,make_model,created_by)
  VALUES(b,br,'BA 2 PA 9998','Vehicle Reversal Test',owner_id) RETURNING id INTO vehicle_id;
  INSERT INTO public.vehicle_activity_logs(id,business_id,vehicle_id,activity_type,activity_date,amount,description,created_by)
  VALUES
    (expense_id,b,vehicle_id,'fuel','2026-10-27',100,'Fuel correction test',owner_id),
    (income_id,b,vehicle_id,'income','2026-10-27',200,'Income correction test',owner_id);
  expense_voucher:=public.post_vehicle_activity_voucher(b,expense_id,bank_id);
  income_voucher:=public.post_vehicle_activity_voucher(b,income_id,bank_id);

  expense_reversal:=public.post_accounting_voucher(jsonb_build_object(
    'id',gen_random_uuid(),'businessId',b,'branchId',br,'periodId',per,
    'date','2026-10-28','reference','VEH-REV-EXP-'||replace(expense_id::text,'-',''),
    'reason','Approved correction: reverse original vehicle fuel voucher',
    'kind','reversal','reversesId',expense_voucher));
  income_reversal:=public.post_accounting_voucher(jsonb_build_object(
    'id',gen_random_uuid(),'businessId',b,'branchId',br,'periodId',per,
    'date','2026-10-28','reference','VEH-REV-INC-'||replace(income_id::text,'-',''),
    'reason','Approved correction: reverse original vehicle income voucher',
    'kind','reversal','reversesId',income_voucher));

  ASSERT (SELECT reverses_id FROM public.accounting_vouchers WHERE id=expense_reversal)=expense_voucher,
    'Expense reversal links to the original voucher';
  ASSERT EXISTS(SELECT 1 FROM public.commerce_journal_entries WHERE source_id=expense_reversal AND account_code='expense_transport' AND credit=100),
    'Expense reversal credits the original expense debit';
  ASSERT EXISTS(SELECT 1 FROM public.commerce_journal_entries WHERE source_id=expense_reversal AND account_code='bank' AND debit=100),
    'Expense reversal debits the original payment account credit';
  ASSERT (SELECT amount FROM public.account_movements WHERE source_type='voucher' AND source_id=expense_reversal AND account_id=bank_id)=100,
    'Expense reversal mirrors the original bank movement';
  ASSERT (SELECT amount FROM public.account_movements WHERE source_type='voucher' AND source_id=income_reversal AND account_id=bank_id)=-200,
    'Other-income reversal mirrors the original bank receipt';

  INSERT INTO public.vehicle_loans(business_id,vehicle_id,lender,principal,annual_interest_rate,start_date,emi_amount,disbursement_method,created_by)
  VALUES(b,vehicle_id,'Direct Seller Finance',10000,10,'2026-10-27',1000,'direct_to_seller',owner_id)
  RETURNING id INTO loan_id;
  disbursement_voucher:=public.post_vehicle_loan_disbursement(b,loan_id);
  disbursement_reversal:=public.post_accounting_voucher(jsonb_build_object(
    'id',gen_random_uuid(),'businessId',b,'branchId',br,'periodId',per,
    'date','2026-10-28','reference','VEH-REV-DISB-'||replace(loan_id::text,'-',''),
    'reason','Approved correction: reverse vehicle loan disbursement',
    'kind','reversal','reversesId',disbursement_voucher));
  ASSERT EXISTS(SELECT 1 FROM public.commerce_journal_entries WHERE source_id=disbursement_reversal AND account_code='vehicle_asset' AND credit=10000),
    'Disbursement reversal credits the original vehicle asset debit';
  ASSERT EXISTS(SELECT 1 FROM public.commerce_journal_entries WHERE source_id=disbursement_reversal AND account_code='vehicle_loan_liability' AND debit=10000),
    'Disbursement reversal debits the original loan liability credit';

  INSERT INTO public.vehicle_loan_payments(business_id,loan_id,payment_date,amount,principal_component,interest_component,created_by)
  VALUES(b,loan_id,'2026-10-27',1000,800,200,owner_id) RETURNING id INTO emi_id;
  emi_voucher:=public.post_vehicle_loan_emi_voucher(b,emi_id,bank_id);
  emi_reversal:=public.post_accounting_voucher(jsonb_build_object(
    'id',gen_random_uuid(),'businessId',b,'branchId',br,'periodId',per,
    'date','2026-10-28','reference','VEH-REV-EMI-'||replace(emi_id::text,'-',''),
    'reason','Approved correction: reverse original vehicle EMI voucher',
    'kind','reversal','reversesId',emi_voucher));
  ASSERT EXISTS(SELECT 1 FROM public.commerce_journal_entries WHERE source_id=emi_reversal AND account_code='vehicle_loan_liability' AND credit=800),
    'EMI reversal credits the original principal reduction';
  ASSERT EXISTS(SELECT 1 FROM public.commerce_journal_entries WHERE source_id=emi_reversal AND account_code='expense_interest' AND credit=200),
    'EMI reversal credits the original interest expense';
  ASSERT (SELECT amount FROM public.account_movements WHERE source_type='voucher' AND source_id=emi_reversal AND account_id=bank_id)=1000,
    'EMI reversal mirrors the original bank payment';

  BEGIN
    PERFORM public.post_accounting_voucher(jsonb_build_object(
      'id',gen_random_uuid(),'businessId',b,'branchId',br,'periodId',per,
      'date','2026-10-29','reference','VEH-REV-DOUBLE-'||replace(expense_id::text,'-',''),
      'reason','Attempt duplicate reversal',
      'kind','reversal','reversesId',expense_voucher));
  EXCEPTION WHEN OTHERS THEN denied:=true;
  END;
  ASSERT denied,'The same vehicle voucher cannot be reversed twice';
  ASSERT EXISTS(SELECT 1 FROM public.vehicle_activity_logs WHERE business_id=b AND id=expense_id),
    'Reversal retains the original operational activity record';
  ASSERT EXISTS(SELECT 1 FROM public.vehicle_loan_payments WHERE business_id=b AND id=emi_id),
    'Reversal retains the original EMI source record';
END
$test$;
ROLLBACK;
