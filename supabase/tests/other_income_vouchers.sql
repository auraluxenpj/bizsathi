-- Isolated disposable PostgreSQL only. All fixtures and postings roll back.
BEGIN;
DO $test$
DECLARE owner_id uuid:=gen_random_uuid();acc uuid:=gen_random_uuid();b uuid;br uuid;per uuid;bank_id uuid;wallet_id uuid;cash_id uuid;cash_income_id uuid;cash_rev_id uuid;cash_req jsonb;cash_revreq jsonb;
 req jsonb;revreq jsonb;income_id uuid;rev_id uuid;denied boolean;
BEGIN
 INSERT INTO auth.users(id,email,email_confirmed_at,raw_user_meta_data,created_at,updated_at)
 VALUES(owner_id,'other-income-owner+'||owner_id||'@example.invalid',now(),'{}',now(),now()),(acc,'other-income-accountant+'||acc||'@example.invalid',now(),'{}',now(),now());
 b:='c0f0ed15-97e4-4859-ac8f-a2d4e81f5b01';
 INSERT INTO public.businesses(id,name,created_by)VALUES(b,'Other Income Test',owner_id);
 INSERT INTO public.business_settings(business_id)VALUES(b);
 PERFORM public.seed_business_access_roles(b);
 INSERT INTO public.business_memberships(business_id,user_id,role_code,status)VALUES
  (b,owner_id,'admin','active'),(b,acc,'accountant','active');
 PERFORM set_config('request.jwt.claims',json_build_object('sub',owner_id,'role','authenticated')::text,true);
 INSERT INTO public.branches(business_id,code,name)VALUES(b,'MAIN','Main')RETURNING id INTO br;
 INSERT INTO public.financial_periods(business_id,name,start_date,end_date)VALUES(b,'Open','2026-01-01','2026-12-31')RETURNING id INTO per;
 INSERT INTO public.branch_memberships(business_id,branch_id,user_id,granted_by)VALUES(b,br,acc,owner_id),(b,br,owner_id,owner_id);
 SET LOCAL ROLE authenticated;
 PERFORM set_config('request.jwt.claims',json_build_object('sub',acc,'role','authenticated')::text,true);
 bank_id:=public.create_payment_account(b,br,per,gen_random_uuid(),'Income Bank','bank',0,'2026-10-27');
 wallet_id:=public.create_payment_account(b,br,per,gen_random_uuid(),'Income Wallet','wallet',0,'2026-10-27');
 cash_id:=public.create_payment_account(b,br,per,gen_random_uuid(),'Income Cash','cash',0,'2026-10-27');
 -- The accountant has explicit branch access for both account setup and voucher posting.
 PERFORM set_config('request.jwt.claims',json_build_object('sub',acc,'role','authenticated')::text,true);
 req:=jsonb_build_object('businessId',b,'branchId',br,'periodId',per,'id',gen_random_uuid(),'date','2026-10-27','reference','INC-1','reason','Commission received into bank','kind','other_income','lines',jsonb_build_array(jsonb_build_object('account','bank','debit','250.50','credit','0'),jsonb_build_object('account','income_commission','debit','0','credit','250.50')));
 denied:=false;BEGIN PERFORM public.post_accounting_voucher(req);EXCEPTION WHEN OTHERS THEN denied:=true;END;
 ASSERT denied,'Direct base RPC cannot bypass named-account income tagging';
 PERFORM set_config('bizsathi.allow_other_income','on',true);
 denied:=false;BEGIN PERFORM public.post_accounting_voucher(req||jsonb_build_object('id',gen_random_uuid(),'reference','GUC-BYPASS'));EXCEPTION WHEN OTHERS THEN denied:=true;END;
 ASSERT denied,'Caller-controlled custom GUC cannot bypass private Other Income posting';
 PERFORM set_config('bizsathi.allow_other_income','off',true);
 income_id:=public.post_accounting_voucher_with_account(req,bank_id);
 ASSERT public.post_accounting_voucher_with_account(req,bank_id)=income_id,'Exact retry is idempotent';
 ASSERT (SELECT count(*) FROM public.commerce_journal_entries WHERE source_id=income_id AND source_type='voucher')=2,'Exactly two income journal lines';
 ASSERT (SELECT sum(amount) FROM public.account_movements WHERE source_type='voucher' AND source_id=income_id)=250.50,'Income increases the selected bank account once';
 denied:=false;BEGIN PERFORM public.post_accounting_voucher_with_account(req,wallet_id);EXCEPTION WHEN OTHERS THEN denied:=true;END;
 ASSERT denied,'Wrong named account kind is rejected';
 ASSERT (SELECT sum(amount) FROM public.account_movements WHERE source_type='voucher' AND source_id=income_id)=250.50,'Wrong account retry cannot duplicate or reassign money';
 denied:=false;BEGIN PERFORM public.post_accounting_voucher(req||jsonb_build_object('id',gen_random_uuid(),'reference','BAD-JOURNAL','kind','journal'));EXCEPTION WHEN OTHERS THEN denied:=true;END;
 ASSERT denied,'Generic journal cannot create income-category postings';
 cash_req:=jsonb_build_object('businessId',b,'branchId',br,'periodId',per,'id',gen_random_uuid(),'date','2026-10-27','reference','INC-CASH-1','reason','Cash incidental income','kind','other_income','lines',jsonb_build_array(jsonb_build_object('account','cash','debit','75.00','credit','0'),jsonb_build_object('account','income_other','debit','0','credit','75.00')));
 cash_income_id:=public.post_accounting_voucher_with_account(cash_req,cash_id);
 ASSERT (SELECT amount FROM public.account_movements WHERE source_type='voucher' AND source_id=cash_income_id AND account_id=cash_id)=75.00,'Cash other income tagged as positive receipt';
 PERFORM set_config('request.jwt.claims',json_build_object('sub',owner_id,'role','authenticated')::text,true);
 cash_revreq:=jsonb_build_object('businessId',b,'branchId',br,'periodId',per,'id',gen_random_uuid(),'date','2026-10-28','reference','REV-INC-CASH-1','reason','Reverse cash incidental income','kind','reversal','reversesId',cash_income_id);
 cash_rev_id:=public.post_accounting_voucher(cash_revreq);
 ASSERT (SELECT sum(amount) FROM public.account_movements WHERE source_type='voucher' AND source_id IN(cash_income_id,cash_rev_id))=0,'Cash receipt reversal restores cash sub-ledger';
 revreq:=jsonb_build_object('businessId',b,'branchId',br,'periodId',per,'id',gen_random_uuid(),'date','2026-10-28','reference','REV-INC-1','reason','Reverse commission receipt','kind','reversal','reversesId',income_id);
 rev_id:=public.post_accounting_voucher(revreq);
 RAISE NOTICE 'BANK_REVERSAL_DEBUG income=% reversal=% rows=%',income_id,rev_id,(SELECT jsonb_agg(jsonb_build_object('source_id',source_id,'account_id',account_id,'amount',amount)) FROM public.account_movements WHERE source_type='voucher' AND source_id IN(income_id,rev_id));
 ASSERT (SELECT coalesce(sum(amount),0) FROM public.account_movements WHERE source_type='voucher' AND source_id IN(income_id,rev_id))=0,'Full reversal restores the bank sub-ledger';
 ASSERT (SELECT sum(debit)-sum(credit) FROM public.commerce_journal_entries WHERE source_id IN(income_id,rev_id))=0,'Original and reversal journals remain balanced';
 ASSERT (SELECT count(*) FROM public.accounting_vouchers WHERE business_id=b AND kind='other_income')=2,'Both bank and cash income vouchers remain recorded';
END $test$;
ROLLBACK;
\echo OTHER INCOME VOUCHER TESTS PASSED
