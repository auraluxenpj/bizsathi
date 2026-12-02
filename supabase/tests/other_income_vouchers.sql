-- Isolated disposable PostgreSQL only. All fixtures and postings roll back.
BEGIN;
DO $test$
DECLARE owner_id uuid:=gen_random_uuid();acc uuid:=gen_random_uuid();b uuid;br uuid;per uuid;bank_id uuid;wallet_id uuid;
 req jsonb;revreq jsonb;income_id uuid;rev_id uuid;denied boolean;
BEGIN
 INSERT INTO auth.users(id,email,email_confirmed_at,raw_user_meta_data,created_at,updated_at)
 VALUES(owner_id,'other-income-owner+'||owner_id||'@example.invalid',now(),'{}',now(),now()),(acc,'other-income-accountant+'||acc||'@example.invalid',now(),'{}',now(),now());
 b:=gen_random_uuid();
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
 PERFORM set_config('request.jwt.claims',json_build_object('sub',owner_id,'role','authenticated')::text,true);
 RAISE NOTICE 'OTHER_INCOME_SETUP auth=%, member=%, admin=%, accountant=%, branch=%, active=%',auth.uid(),public.is_business_member(b),public.has_business_role(b,'admin'),public.has_business_role(b,'accountant'),public.can_access_branch(b,br),(SELECT is_active FROM public.branches WHERE id=br);
 bank_id:=public.create_payment_account(b,br,per,gen_random_uuid(),'Income Bank','bank',0,'2026-10-27');
 wallet_id:=public.create_payment_account(b,br,per,gen_random_uuid(),'Income Wallet','wallet',0,'2026-10-27');
 -- Account setup is owner-authorized; voucher posting below is tested as the accountant.
 PERFORM set_config('request.jwt.claims',json_build_object('sub',acc,'role','authenticated')::text,true);
 req:=jsonb_build_object('businessId',b,'branchId',br,'periodId',per,'id',gen_random_uuid(),'date','2026-10-27','reference','INC-1','reason','Commission received into bank','kind','other_income','lines',jsonb_build_array(jsonb_build_object('account','bank','debit','250.50','credit','0'),jsonb_build_object('account','income_commission','debit','0','credit','250.50')));
 denied:=false;BEGIN PERFORM public.post_accounting_voucher(req);EXCEPTION WHEN OTHERS THEN denied:=true;END;
 ASSERT denied,'Direct base RPC cannot bypass named-account income tagging';
 income_id:=public.post_accounting_voucher_with_account(req,bank_id);
 ASSERT public.post_accounting_voucher_with_account(req,bank_id)=income_id,'Exact retry is idempotent';
 ASSERT (SELECT count(*) FROM public.commerce_journal_entries WHERE source_id=income_id AND source_type='voucher')=2,'Exactly two income journal lines';
 ASSERT (SELECT sum(amount) FROM public.account_movements WHERE source_type='voucher' AND source_id=income_id)=250.50,'Income increases the selected bank account once';
 denied:=false;BEGIN PERFORM public.post_accounting_voucher_with_account(req,wallet_id);EXCEPTION WHEN OTHERS THEN denied:=true;END;
 ASSERT denied,'Wrong named account kind is rejected';
 ASSERT (SELECT sum(amount) FROM public.account_movements WHERE source_type='voucher' AND source_id=income_id)=250.50,'Wrong account retry cannot duplicate or reassign money';
 denied:=false;BEGIN PERFORM public.post_accounting_voucher(req||jsonb_build_object('id',gen_random_uuid(),'reference','BAD-JOURNAL','kind','journal'));EXCEPTION WHEN OTHERS THEN denied:=true;END;
 ASSERT denied,'Generic journal cannot create income-category postings';
 PERFORM set_config('request.jwt.claims',json_build_object('sub',owner_id,'role','authenticated')::text,true);
 revreq:=jsonb_build_object('businessId',b,'branchId',br,'periodId',per,'id',gen_random_uuid(),'date','2026-10-28','reference','REV-INC-1','reason','Reverse commission receipt','kind','reversal','reversesId',income_id);
 rev_id:=public.post_accounting_voucher(revreq);
 ASSERT (SELECT sum(amount) FROM public.account_movements WHERE source_type='voucher' AND source_id IN(income_id,rev_id))=0,'Full reversal restores the bank sub-ledger';
 ASSERT (SELECT sum(debit)-sum(credit) FROM public.commerce_journal_entries WHERE source_id IN(income_id,rev_id))=0,'Original and reversal journals remain balanced';
 ASSERT (SELECT count(*) FROM public.accounting_vouchers WHERE business_id=b AND kind='other_income')=1,'One immutable income voucher recorded';
END $test$;
ROLLBACK;
\echo OTHER INCOME VOUCHER TESTS PASSED
