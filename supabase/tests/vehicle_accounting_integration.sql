-- Isolated disposable PostgreSQL only. Fixtures and voucher postings always roll back.
BEGIN;
DO $test$
DECLARE
  owner_id uuid:=gen_random_uuid();
  staff_id uuid:=gen_random_uuid();
  b uuid:='c0f0ed15-97e4-4859-ac8f-a2d4e81f5b01';
  br uuid; per uuid; bank_id uuid; vehicle_id uuid;
  expense_id uuid:=gen_random_uuid(); income_id uuid:=gen_random_uuid(); trip_id uuid:=gen_random_uuid();
  expense_voucher uuid; income_voucher uuid; denied boolean;
BEGIN
  INSERT INTO auth.users(id,email,email_confirmed_at,raw_user_meta_data,created_at,updated_at)
  VALUES(owner_id,'vehicle-accounting+'||owner_id||'@example.invalid',now(),'{}',now(),now()),
        (staff_id,'vehicle-accounting-staff+'||staff_id||'@example.invalid',now(),'{}',now(),now());
  INSERT INTO public.businesses(id,name,created_by) VALUES(b,'Vehicle Accounting Test',owner_id);
  INSERT INTO public.business_settings(business_id) VALUES(b);
  PERFORM public.seed_business_access_roles(b);
  INSERT INTO public.business_memberships(business_id,user_id,role_code,status)
  VALUES(b,owner_id,'admin','active'),(b,staff_id,'staff','active');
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
  INSERT INTO public.vehicle_activity_logs(id,business_id,vehicle_id,activity_type,activity_date,amount,description,created_by)
  VALUES
    (expense_id,b,vehicle_id,'fuel','2026-10-27',2500,'Fuel refill',owner_id),
    (income_id,b,vehicle_id,'income','2026-10-27',5000,'Trip income',owner_id),
    (trip_id,b,vehicle_id,'trip','2026-10-27',0,'Daily trip log',owner_id);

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
END $test$;
ROLLBACK;
\echo VEHICLE ACCOUNTING INTEGRATION TESTS PASSED
