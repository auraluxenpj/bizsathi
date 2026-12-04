-- Isolated disposable PostgreSQL only. Fixtures and voucher postings always roll back.
BEGIN;
DO $test$
DECLARE
  owner_id uuid:=gen_random_uuid();
  staff_id uuid:=gen_random_uuid();
  branchless_accountant_id uuid:=gen_random_uuid();
  b uuid:='c0f0ed15-97e4-4859-ac8f-a2d4e81f5b01';
  br uuid; per uuid; bank_id uuid; vehicle_id uuid;
  expense_id uuid:=gen_random_uuid(); income_id uuid:=gen_random_uuid(); trip_id uuid:=gen_random_uuid();
  expense_voucher uuid; income_voucher uuid; denied boolean; loan_direct uuid; loan_bank uuid; disbursement_voucher uuid; emi_id uuid; emi_voucher uuid;
BEGIN
  INSERT INTO auth.users(id,email,email_confirmed_at,raw_user_meta_data,created_at,updated_at)
  VALUES(owner_id,'vehicle-accounting+'||owner_id||'@example.invalid',now(),'{}',now(),now()),
        (staff_id,'vehicle-accounting-staff+'||staff_id||'@example.invalid',now(),'{}',now(),now()),
        (branchless_accountant_id,'vehicle-accounting-branchless+'||branchless_accountant_id||'@example.invalid',now(),'{}',now(),now());
  INSERT INTO public.businesses(id,name,created_by) VALUES(b,'Vehicle Accounting Test',owner_id);
  INSERT INTO public.business_settings(business_id) VALUES(b);
  PERFORM public.seed_business_access_roles(b);
  INSERT INTO public.business_memberships(business_id,user_id,role_code,status)
  VALUES(b,owner_id,'admin','active'),(b,staff_id,'staff','active'),(b,branchless_accountant_id,'accountant','active');
  PERFORM set_config('request.jwt.claims',json_build_object('sub',owner_id,'role','authenticated')::text,true);
  INSERT INTO public.branches(business_id,code,name) VALUES(b,'MAIN','Main') RETURNING id INTO br;
  INSERT INTO public.financial_periods(business_id,name,start_date,end_date)
  VALUES(b,'Open','2026-01-01','2026-12-31') RETURNING id INTO per;
  INSERT INTO public.branch_memberships(business_id,branch_id,user_id,granted_by)
  VALUES(b,br,owner_id,owner_id),(b,br,staff_id,owner_id);
  SET LOCAL ROLE authenticated;
  bank_id:=public.create_payment_account(b,br,per,gen_random_uuid(),'Vehicle Bank','bank',0,'2026-10-27');
  INSERT INTO public.vehicle_records(business_id,branch_id,registration_number,make_model,created_by)
  VALUES(b,br,'BA 2 PA 9999','Vehicle Test',owner_id) RETURNING id INTO vehicle_id;
  INSERT INTO public.vehicle_activity_logs(id,business_id,vehicle_id,activity_type,activity_date,odometer,amount,description,created_by)
  VALUES
    (expense_id,b,vehicle_id,'fuel','2026-10-27',90,2500,'Fuel refill',owner_id),
    (income_id,b,vehicle_id,'income','2026-10-27',NULL,5000,'Trip income',owner_id),
    (trip_id,b,vehicle_id,'trip','2026-10-27',110,0,'Daily trip log',owner_id);

  -- The odometer master follows the highest recorded reading, including trip-only logs.
  ASSERT (SELECT current_odometer FROM public.vehicle_records WHERE business_id=b AND id=vehicle_id)=110,
    'A newly recorded trip odometer updates the vehicle master';
  INSERT INTO public.vehicle_activity_logs(business_id,vehicle_id,activity_type,activity_date,odometer,amount,description,created_by)
  VALUES(b,vehicle_id,'trip','2026-10-26',105,0,'Historical trip log',owner_id);
  ASSERT (SELECT current_odometer FROM public.vehicle_records WHERE business_id=b AND id=vehicle_id)=110,
    'A lower historical odometer reading never rolls back the vehicle master';

  expense_voucher:=public.post_vehicle_activity_voucher(b,expense_id,bank_id);
  ASSERT public.post_vehicle_activity_voucher(b,expense_id,bank_id)=expense_voucher,'Expense posting is idempotent';
  ASSERT (SELECT kind FROM public.accounting_vouchers WHERE id=expense_voucher)='expense','Fuel posts as expense voucher';
  ASSERT (SELECT count(*) FROM public.commerce_journal_entries WHERE source_id=expense_voucher AND source_type='voucher')=2,'Expense has two balanced journal lines';
  ASSERT EXISTS(SELECT 1 FROM public.commerce_journal_entries WHERE source_id=expense_voucher AND account_code='expense_transport' AND debit=2500),'Fuel is classified as Transport Expense';
  ASSERT (SELECT amount FROM public.account_movements WHERE source_type='voucher' AND source_id=expense_voucher AND account_id=bank_id)=-2500,'Expense is tagged to the selected named bank account';

  income_voucher:=public.post_vehicle_activity_voucher(b,income_id,bank_id);
  ASSERT public.post_vehicle_activity_voucher(b,income_id,bank_id)=income_voucher,'Income posting is idempotent';
  ASSERT (SELECT kind FROM public.accounting_vouchers WHERE id=income_voucher)='other_income','Vehicle income posts as Other Income';
  ASSERT (SELECT amount FROM public.account_movements WHERE source_type='voucher' AND source_id=income_voucher AND account_id=bank_id)=5000,'Income is tagged to the selected named bank account';
  ASSERT (SELECT count(*) FROM public.vehicle_accounting_links WHERE business_id=b)=2,'Each posted activity has exactly one accounting link';

  -- Lender pays the vehicle seller directly: debit vehicle asset, credit loan liability.
  INSERT INTO public.vehicle_loans(business_id,vehicle_id,lender,principal,annual_interest_rate,start_date,emi_amount,disbursement_method,created_by)
  VALUES(b,vehicle_id,'Direct Seller Finance',200000,10,'2026-10-27',10000,'direct_to_seller',owner_id)
  RETURNING id INTO loan_direct;
  disbursement_voucher:=public.post_vehicle_loan_disbursement(b,loan_direct);
  ASSERT public.post_vehicle_loan_disbursement(b,loan_direct)=disbursement_voucher,'Direct-seller disbursement posting is idempotent';
  ASSERT EXISTS(SELECT 1 FROM public.commerce_journal_entries WHERE source_id=disbursement_voucher AND account_code='vehicle_asset' AND debit=200000),'Direct-seller disbursement debits vehicle asset';
  ASSERT EXISTS(SELECT 1 FROM public.commerce_journal_entries WHERE source_id=disbursement_voucher AND account_code='vehicle_loan_liability' AND credit=200000),'Disbursement credits vehicle loan liability';
  ASSERT NOT EXISTS(SELECT 1 FROM public.account_movements WHERE source_type='voucher' AND source_id=disbursement_voucher),'Direct-seller disbursement does not fabricate a bank movement';

  -- Lender credits the business bank: debit bank and credit loan liability.
  INSERT INTO public.vehicle_loans(business_id,vehicle_id,lender,principal,annual_interest_rate,start_date,emi_amount,disbursement_method,disbursement_account_id,created_by)
  VALUES(b,vehicle_id,'Bank Credit Finance',150000,9,'2026-10-27',8000,'business_account',bank_id,owner_id)
  RETURNING id INTO loan_bank;
  disbursement_voucher:=public.post_vehicle_loan_disbursement(b,loan_bank);
  ASSERT EXISTS(SELECT 1 FROM public.commerce_journal_entries WHERE source_id=disbursement_voucher AND account_code='bank' AND debit=150000),'Bank-credit disbursement debits the receiving bank';
  ASSERT (SELECT amount FROM public.account_movements WHERE source_type='voucher' AND source_id=disbursement_voucher AND account_id=bank_id)=150000,'Bank-credit disbursement creates the matching bank movement';

  -- EMI reduces principal liability, books interest expense, and credits the selected bank.
  INSERT INTO public.vehicle_loan_payments(business_id,loan_id,payment_date,amount,principal_component,interest_component,created_by)
  VALUES(b,loan_direct,'2026-10-27',10000,8000,2000,owner_id) RETURNING id INTO emi_id;
  emi_voucher:=public.post_vehicle_loan_emi_voucher(b,emi_id,bank_id);
  ASSERT public.post_vehicle_loan_emi_voucher(b,emi_id,bank_id)=emi_voucher,'EMI posting is idempotent';
  ASSERT EXISTS(SELECT 1 FROM public.commerce_journal_entries WHERE source_id=emi_voucher AND account_code='vehicle_loan_liability' AND debit=8000),'EMI principal reduces loan liability';
  ASSERT EXISTS(SELECT 1 FROM public.commerce_journal_entries WHERE source_id=emi_voucher AND account_code='expense_interest' AND debit=2000),'EMI interest is recorded as interest expense';
  ASSERT EXISTS(SELECT 1 FROM public.commerce_journal_entries WHERE source_id=emi_voucher AND account_code='bank' AND credit=10000),'EMI credits the selected bank account';
  ASSERT (SELECT amount FROM public.account_movements WHERE source_type='voucher' AND source_id=emi_voucher AND account_id=bank_id)=-10000,'EMI creates the matching bank payment movement';

  PERFORM set_config('request.jwt.claims',json_build_object('sub',staff_id,'role','authenticated')::text,true);
  denied:=false;
  BEGIN PERFORM public.post_vehicle_activity_voucher(b,expense_id,bank_id); EXCEPTION WHEN OTHERS THEN denied:=true; END;
  ASSERT denied,'Staff cannot post or retrieve an existing vehicle voucher';
  PERFORM set_config('request.jwt.claims',json_build_object('sub',owner_id,'role','authenticated')::text,true);

  denied:=false;
  BEGIN PERFORM public.post_vehicle_activity_voucher(b,trip_id,bank_id); EXCEPTION WHEN OTHERS THEN denied:=true; END;
  ASSERT denied,'Trip-only logs cannot be posted as income or expense';
  denied:=false;
  BEGIN PERFORM public.post_vehicle_activity_voucher(b,expense_id,gen_random_uuid()); EXCEPTION WHEN OTHERS THEN denied:=true; END;
  ASSERT denied,'An account outside the business cannot be used';

  -- A business accountant without branch membership must not read or create
  -- vehicle records for another branch, even though expenses.create is granted.
  PERFORM set_config('request.jwt.claims',json_build_object('sub',branchless_accountant_id,'role','authenticated')::text,true);
  ASSERT public.has_permission(b,'expenses.create'),'Accountant fixture has the expected business permission';
  ASSERT NOT public.can_access_branch(b,br),'Accountant fixture has no access to the vehicle branch';
  ASSERT (SELECT count(*) FROM public.vehicle_records WHERE business_id=b)=0,'Branchless accountant cannot read vehicle master rows';
  ASSERT (SELECT count(*) FROM public.vehicle_activity_logs WHERE business_id=b)=0,'Branchless accountant cannot read vehicle activity';
  ASSERT (SELECT count(*) FROM public.vehicle_loans WHERE business_id=b)=0,'Branchless accountant cannot read vehicle loans';
  ASSERT (SELECT count(*) FROM public.vehicle_loan_payments WHERE business_id=b)=0,'Branchless accountant cannot read EMI payments';
  ASSERT (SELECT count(*) FROM public.vehicle_accounting_links WHERE business_id=b)=0,'Branchless accountant cannot read activity accounting links';
  ASSERT (SELECT count(*) FROM public.vehicle_loan_accounting_links WHERE business_id=b)=0,'Branchless accountant cannot read loan accounting links';

  denied:=false;
  BEGIN
    INSERT INTO public.vehicle_records(business_id,branch_id,registration_number,make_model,created_by)
    VALUES(b,br,'BA 2 PA 1111','Unauthorized Vehicle',branchless_accountant_id);
  EXCEPTION WHEN OTHERS THEN denied:=true; END;
  ASSERT denied,'Branchless accountant cannot create a vehicle in an inaccessible branch';

  denied:=false;
  BEGIN
    INSERT INTO public.vehicle_activity_logs(business_id,vehicle_id,activity_type,activity_date,amount,created_by)
    VALUES(b,vehicle_id,'fuel','2026-10-27',100,branchless_accountant_id);
  EXCEPTION WHEN OTHERS THEN denied:=true; END;
  ASSERT denied,'Branchless accountant cannot create activity for an inaccessible vehicle';

  denied:=false;
  BEGIN
    INSERT INTO public.vehicle_loans(business_id,vehicle_id,lender,principal,annual_interest_rate,start_date,emi_amount,created_by)
    VALUES(b,vehicle_id,'Unauthorized Lender',10000,5,'2026-10-27',500,branchless_accountant_id);
  EXCEPTION WHEN OTHERS THEN denied:=true; END;
  ASSERT denied,'Branchless accountant cannot create a loan for an inaccessible vehicle';

  denied:=false;
  BEGIN
    INSERT INTO public.vehicle_loan_payments(business_id,loan_id,payment_date,amount,principal_component,interest_component,created_by)
    VALUES(b,loan_direct,'2026-10-27',100,80,20,branchless_accountant_id);
  EXCEPTION WHEN OTHERS THEN denied:=true; END;
  ASSERT denied,'Branchless accountant cannot create EMI records for an inaccessible vehicle';
  -- Until the approved vehicle adapter is installed, direct mutation remains denied.
  ASSERT NOT has_table_privilege('authenticated','public.vehicle_records','UPDATE'), 'Vehicle master direct updates remain denied';
  ASSERT NOT has_table_privilege('authenticated','public.vehicle_records','DELETE'), 'Vehicle master direct deletes remain denied';
  ASSERT NOT has_table_privilege('authenticated','public.vehicle_drivers','UPDATE'), 'Driver direct updates remain denied';
  ASSERT NOT has_table_privilege('authenticated','public.vehicle_drivers','DELETE'), 'Driver direct deletes remain denied';
  ASSERT NOT has_table_privilege('authenticated','public.vehicle_activity_logs','UPDATE'), 'Vehicle activity direct updates remain denied';
  ASSERT NOT has_table_privilege('authenticated','public.vehicle_activity_logs','DELETE'), 'Vehicle activity direct deletes remain denied';
  ASSERT NOT has_table_privilege('authenticated','public.vehicle_loans','UPDATE'), 'Vehicle loan direct updates remain denied';
  ASSERT NOT has_table_privilege('authenticated','public.vehicle_loans','DELETE'), 'Vehicle loan direct deletes remain denied';
  ASSERT NOT has_table_privilege('authenticated','public.vehicle_loan_payments','UPDATE'), 'Vehicle EMI direct updates remain denied';
  ASSERT NOT has_table_privilege('authenticated','public.vehicle_loan_payments','DELETE'), 'Vehicle EMI direct deletes remain denied';
  ASSERT NOT has_table_privilege('authenticated','public.vehicle_accounting_links','INSERT'), 'Activity accounting links cannot be forged by clients';
  ASSERT NOT has_table_privilege('authenticated','public.vehicle_loan_accounting_links','INSERT'), 'Loan accounting links cannot be forged by clients';
END $test$;
ROLLBACK;
\echo VEHICLE ACCOUNTING INTEGRATION TESTS PASSED
