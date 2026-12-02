-- Isolated disposable PostgreSQL only. Fixtures and postings always roll back.
BEGIN;
DO $test$
DECLARE owner_id uuid:=gen_random_uuid();other_id uuid:=gen_random_uuid();acc uuid:=gen_random_uuid();staff uuid:=gen_random_uuid();viewer uuid:=gen_random_uuid();b uuid;other_b uuid;br uuid;br2 uuid;per uuid;closed_per uuid;req jsonb;revreq jsonb;income_req jsonb;income_rev_req jsonb;v uuid;rev uuid;income_v uuid;income_rev uuid;income_account uuid;denied boolean;bad jsonb;before_count bigint;line jsonb;
BEGIN
 INSERT INTO auth.users(id,email,email_confirmed_at,raw_user_meta_data,created_at,updated_at) SELECT u,'test+'||u||'@example.invalid',now(),'{}',now(),now() FROM unnest(ARRAY[owner_id,other_id,acc,staff,viewer])u;
 b:='c0f0ed15-97e4-4859-ac8f-a2d4e81f5b01';other_b:=gen_random_uuid();
 INSERT INTO public.businesses(id,name,created_by)VALUES(b,'Voucher A',owner_id),(other_b,'Voucher B',other_id);
 INSERT INTO public.business_settings(business_id)VALUES(b),(other_b);
 PERFORM public.seed_business_access_roles(b);PERFORM public.seed_business_access_roles(other_b);
 INSERT INTO public.business_memberships(business_id,user_id,role_code,status)VALUES
  (b,owner_id,'admin','active'),(b,acc,'accountant','active'),(b,staff,'staff','active'),(b,viewer,'viewer','active'),
  (other_b,other_id,'admin','active');
 INSERT INTO public.branches(business_id,code,name)VALUES(b,'A','A')RETURNING id INTO br;
 INSERT INTO public.branches(business_id,code,name)VALUES(b,'B','B')RETURNING id INTO br2;
 INSERT INTO public.financial_periods(business_id,name,start_date,end_date)VALUES(b,'Open','2026-01-01','2026-12-31')RETURNING id INTO per;
 INSERT INTO public.financial_periods(business_id,name,start_date,end_date)VALUES(b,'Prior','2025-01-01','2025-12-31')RETURNING id INTO closed_per;
 INSERT INTO public.branch_memberships(business_id,branch_id,user_id,granted_by)VALUES
  (b,br,acc,owner_id),(b,br,staff,owner_id),(b,br,viewer,owner_id);
 PERFORM set_config('request.jwt.claims',json_build_object('sub',owner_id,'role','authenticated')::text,true);
 SET LOCAL ROLE authenticated;
 PERFORM public.set_financial_period_status(closed_per,'closed');
 req:=jsonb_build_object('businessId',b,'branchId',br,'periodId',per,'id',gen_random_uuid(),'date','2026-10-27','reference','EXP-1','reason','Rent','kind','expense','lines',jsonb_build_array(jsonb_build_object('account','expense_rent','debit','100.25','credit','0'),jsonb_build_object('account','bank','debit','0','credit','100.25')));
 PERFORM set_config('request.jwt.claims',json_build_object('sub',acc,'role','authenticated')::text,true);v:=public.post_accounting_voucher(req);ASSERT public.post_accounting_voucher(req)=v,'Unchanged retry returns same voucher';ASSERT (SELECT count(*) FROM public.commerce_journal_entries WHERE source_id=v)=2,'Exactly two posted lines';ASSERT (SELECT sum(debit)-sum(credit) FROM public.commerce_journal_entries WHERE source_id=v)=0,'Balanced original';ASSERT (SELECT actor_id FROM public.accounting_vouchers WHERE id=v)=acc,'Trusted actor';
 income_account:=public.create_payment_account(b,br,per,gen_random_uuid(),'Other income bank','bank',0,'2026-10-27');
 income_req:=jsonb_build_object('businessId',b,'branchId',br,'periodId',per,'id',gen_random_uuid(),'date','2026-10-27','reference','INC-1','reason','Non-invoice other income','kind','other_income','lines',jsonb_build_array(jsonb_build_object('account','bank','debit','50.00','credit','0'),jsonb_build_object('account','income_other','debit','0','credit','50.00')));
 income_v:=public.post_other_income_voucher_with_account(income_req,income_account);ASSERT public.post_other_income_voucher_with_account(income_req,income_account)=income_v,'Other income retry returns same voucher';ASSERT (SELECT kind FROM public.accounting_vouchers WHERE id=income_v)='other_income','Other income voucher kind';ASSERT (SELECT sum(debit)-sum(credit) FROM public.commerce_journal_entries WHERE source_id=income_v)=0,'Other income voucher balanced';ASSERT (SELECT amount FROM public.account_movements WHERE source_type='voucher' AND source_id=income_v AND account_id=income_account)=50.00,'Other income tagged as positive receipt';ASSERT jsonb_array_length(public.read_accounting_snapshot(b,br,'2026-12-31')->'vouchers')=2,'Both voucher types appear in snapshot';
 before_count:=(SELECT count(*) FROM public.accounting_vouchers WHERE business_id=b);
 FOR bad IN SELECT x FROM unnest(ARRAY[
 req||jsonb_build_object('reason','Changed'),
 req||jsonb_build_object('id',gen_random_uuid(),'reference','BAD-1','lines',jsonb_build_array(jsonb_build_object('account','cash','debit','100.25','credit','0'),jsonb_build_object('account','bank','debit','0','credit','100.25'))),
 req||jsonb_build_object('id',gen_random_uuid(),'reference','BAD-2','lines',jsonb_build_array(jsonb_build_object('account','expense_rent','debit','100.251','credit','0'),jsonb_build_object('account','bank','debit','0','credit','100.251'))),
 req||jsonb_build_object('id',gen_random_uuid(),'reference','BAD-3','lines',jsonb_build_array(jsonb_build_object('account','expense_rent','debit','100','credit','0'),jsonb_build_object('account','bank','debit','0','credit','99'))),
 req||jsonb_build_object('id',gen_random_uuid(),'reference','BAD-4','branchId',br2),
 req||jsonb_build_object('id',gen_random_uuid(),'reference','BAD-5','periodId',closed_per,'date','2025-10-27'),
 req||jsonb_build_object('id',gen_random_uuid(),'reference','BAD-6','date','2027-01-01'),
 req||jsonb_build_object('id',gen_random_uuid(),'reference','BAD-7','lines',jsonb_build_array(jsonb_build_object('account','expense_rent','debit','NaN','credit','0'),jsonb_build_object('account','bank','debit','0','credit','NaN'))),
 income_req||jsonb_build_object('id',gen_random_uuid(),'reference','BAD-INCOME-DIRECTION','lines',jsonb_build_array(jsonb_build_object('account','income_other','debit','50','credit','0'),jsonb_build_object('account','bank','debit','0','credit','50'))),
 req||jsonb_build_object('id',gen_random_uuid(),'reference','BAD-JOURNAL-INCOME','kind','journal','lines',jsonb_build_array(jsonb_build_object('account','bank','debit','50','credit','0'),jsonb_build_object('account','income_other','debit','0','credit','50')))
 ]) x LOOP denied:=false;BEGIN PERFORM public.post_accounting_voucher(bad);EXCEPTION WHEN OTHERS THEN denied:=true;END;ASSERT denied,'Invalid request rejected';END LOOP;
 FOR line IN SELECT to_jsonb(x) FROM unnest(ARRAY['receivable','payable','sales','purchases','vat_input','vat_output','counter_clearing','income_other','unknown'])x LOOP
 denied:=false;BEGIN PERFORM public.post_accounting_voucher(req||jsonb_build_object('id',gen_random_uuid(),'reference','PROTECTED','lines',jsonb_build_array(jsonb_build_object('account',line#>>'{}','debit','100.25','credit','0'),jsonb_build_object('account','bank','debit','0','credit','100.25'))));EXCEPTION WHEN OTHERS THEN denied:=true;END;ASSERT denied,'Protected accounts denied';END LOOP;
 ASSERT (SELECT count(*) FROM public.accounting_vouchers WHERE business_id=b)=before_count,'Failures leave no header';
 revreq:=jsonb_build_object('businessId',b,'branchId',br,'periodId',per,'id',gen_random_uuid(),'date','2026-10-28','reference','REV-1','reason','Correct rent entry','kind','reversal','reversesId',v);
 denied:=false;BEGIN PERFORM public.post_accounting_voucher(revreq);EXCEPTION WHEN raise_exception THEN denied:=true;END;ASSERT denied,'Accountant cannot reverse';
 PERFORM set_config('request.jwt.claims',json_build_object('sub',staff,'role','authenticated')::text,true);denied:=false;BEGIN PERFORM public.post_accounting_voucher(req||jsonb_build_object('id',gen_random_uuid(),'reference','STAFF'));EXCEPTION WHEN raise_exception THEN denied:=true;END;ASSERT denied,'Staff posting denied';
 PERFORM set_config('request.jwt.claims',json_build_object('sub',viewer,'role','authenticated')::text,true);denied:=false;BEGIN PERFORM public.post_accounting_voucher(req||jsonb_build_object('id',gen_random_uuid(),'reference','VIEWER'));EXCEPTION WHEN raise_exception THEN denied:=true;END;ASSERT denied,'Viewer posting denied';ASSERT (SELECT count(*) FROM public.accounting_vouchers WHERE id=v)=1,'Viewer authorized read';
 PERFORM set_config('request.jwt.claims',json_build_object('sub',other_id,'role','authenticated')::text,true);ASSERT (SELECT count(*) FROM public.accounting_vouchers WHERE business_id=b)=0,'Cross tenant hidden';denied:=false;BEGIN PERFORM public.post_accounting_voucher(req||jsonb_build_object('id',gen_random_uuid(),'reference','OTHER'));EXCEPTION WHEN raise_exception THEN denied:=true;END;ASSERT denied,'Cross tenant write denied';
 PERFORM set_config('request.jwt.claims',json_build_object('sub',owner_id,'role','authenticated')::text,true);
 FOR bad IN SELECT x FROM unnest(ARRAY[revreq||jsonb_build_object('date','2026-10-26'),revreq||jsonb_build_object('branchId',br2),revreq||jsonb_build_object('reversesId',gen_random_uuid()),revreq||jsonb_build_object('periodId',closed_per,'date','2025-10-28')])x LOOP denied:=false;BEGIN PERFORM public.post_accounting_voucher(bad);EXCEPTION WHEN OTHERS THEN denied:=true;END;ASSERT denied,'Invalid reversal denied';END LOOP;
 denied:=false;BEGIN PERFORM public.post_accounting_voucher(revreq||jsonb_build_object('lines',req->'lines'));EXCEPTION WHEN OTHERS THEN denied:=true;END;ASSERT denied,'Caller reversal lines denied';
 denied:=false;BEGIN PERFORM public.post_accounting_voucher(req||jsonb_build_object('id',gen_random_uuid(),'reference','SPOOF','actor_id',owner_id));EXCEPTION WHEN OTHERS THEN denied:=true;END;ASSERT denied,'Caller actor denied';
 rev:=public.post_accounting_voucher(revreq);ASSERT public.post_accounting_voucher(revreq)=rev,'Reversal retry once';ASSERT (SELECT count(*) FROM public.commerce_journal_entries WHERE source_id=rev)=2,'Full reversal line count';ASSERT NOT EXISTS((SELECT account_code,debit,credit FROM public.commerce_journal_entries WHERE source_id=rev) EXCEPT ALL (SELECT account_code,credit,debit FROM public.commerce_journal_entries WHERE source_id=v)),'Every original line swapped';ASSERT (SELECT sum(debit)-sum(credit) FROM public.commerce_journal_entries WHERE source_id IN(v,rev))=0,'Combined balance';
 income_rev_req:=jsonb_build_object('businessId',b,'branchId',br,'periodId',per,'id',gen_random_uuid(),'date','2026-10-29','reference','REV-INC-1','reason','Reverse other income receipt','kind','reversal','reversesId',income_v);
 income_rev:=public.post_accounting_voucher(income_rev_req);ASSERT (SELECT sum(debit)-sum(credit) FROM public.commerce_journal_entries WHERE source_id=income_rev)=0,'Other income reversal balanced';ASSERT NOT EXISTS((SELECT account_code,debit,credit FROM public.commerce_journal_entries WHERE source_id=income_rev) EXCEPT ALL (SELECT account_code,credit,debit FROM public.commerce_journal_entries WHERE source_id=income_v)),'Other income reversal swaps all lines';ASSERT (SELECT amount FROM public.account_movements WHERE source_type='voucher' AND source_id=income_rev AND account_id=income_account)=-50.00,'Other income reversal mirrors named account movement';
 denied:=false;BEGIN PERFORM public.post_accounting_voucher(revreq||jsonb_build_object('id',gen_random_uuid(),'reference','REV-2'));EXCEPTION WHEN OTHERS THEN denied:=true;END;ASSERT denied,'Duplicate reversal denied';
 denied:=false;BEGIN PERFORM public.post_accounting_voucher(revreq||jsonb_build_object('id',gen_random_uuid(),'reference','CHAIN','reversesId',rev));EXCEPTION WHEN OTHERS THEN denied:=true;END;ASSERT denied,'Reversal chain denied';
 denied:=false;BEGIN UPDATE public.accounting_vouchers SET reason='Changed' WHERE id=v;EXCEPTION WHEN insufficient_privilege THEN denied:=true;END;ASSERT denied,'Header direct update denied';
 denied:=false;BEGIN DELETE FROM public.commerce_journal_entries WHERE source_id=v;EXCEPTION WHEN insufficient_privilege THEN denied:=true;END;ASSERT denied,'Line deletion denied';
 RESET ROLE;ASSERT (SELECT count(*) FROM public.audit_logs WHERE entity_table='accounting_vouchers' AND business_id=b)=4,'All voucher and reversal headers audited';
 denied:=false;BEGIN UPDATE public.accounting_vouchers SET reason='Changed' WHERE id=v;EXCEPTION WHEN insufficient_privilege THEN denied:=true;END;ASSERT denied,'Privileged immutable header';
 SET LOCAL ROLE anon;denied:=false;BEGIN PERFORM public.post_accounting_voucher(req);EXCEPTION WHEN insufficient_privilege THEN denied:=true;END;ASSERT denied,'Anonymous execution denied';RESET ROLE;
 SET CONSTRAINTS ALL IMMEDIATE;
END $test$;
ROLLBACK;
\echo VOUCHER ISOLATION TESTS PASSED