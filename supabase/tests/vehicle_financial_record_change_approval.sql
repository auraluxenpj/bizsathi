-- Isolated disposable PostgreSQL only. Financial correction approvals are unposted-only in this stage.
BEGIN;
DO $test$
DECLARE
  owner_id uuid:=gen_random_uuid();
  requester_id uuid:=gen_random_uuid();
  reviewer_id uuid:=gen_random_uuid();
  b uuid:='c0f0ed15-97e4-4859-ac8f-a2d4e81f5b01';
  br uuid; per uuid; bank_id uuid; vehicle_id uuid; activity_id uuid; loan_id uuid; loan_no_payments uuid; emi_id uuid; voucher_id uuid;
  request_id uuid; decision_id uuid; execution_id uuid; denied boolean;
BEGIN
  INSERT INTO auth.users(id,email,email_confirmed_at,raw_user_meta_data,created_at,updated_at)
  VALUES
    (owner_id,'vehicle-financial-owner+'||owner_id||'@example.invalid',now(),'{}',now(),now()),
    (requester_id,'vehicle-financial-requester+'||requester_id||'@example.invalid',now(),'{}',now(),now()),
    (reviewer_id,'vehicle-financial-reviewer+'||reviewer_id||'@example.invalid',now(),'{}',now(),now());
  INSERT INTO public.businesses(id,name,created_by) VALUES(b,'Vehicle Financial Change Test',owner_id);
  INSERT INTO public.business_settings(business_id) VALUES(b);
  PERFORM public.seed_business_access_roles(b);
  INSERT INTO public.business_memberships(business_id,user_id,role_code,status)
  VALUES(b,owner_id,'admin','active'),(b,requester_id,'staff','active'),(b,reviewer_id,'admin','active');
  INSERT INTO public.business_member_access_roles(business_id,user_id,role_id,assigned_by,is_default)
  SELECT b,u.user_id,r.id,owner_id,true
  FROM (VALUES(owner_id,'legacy_admin'),(requester_id,'legacy_staff'),(reviewer_id,'legacy_admin')) u(user_id,role_code)
  JOIN public.business_access_roles r ON r.business_id=b AND r.code=u.role_code
  ON CONFLICT (business_id,user_id,role_id) DO NOTHING;
  INSERT INTO public.business_access_role_permissions(business_id,role_id,permission)
  SELECT b,r.id,p.permission FROM public.business_access_roles r
  CROSS JOIN (VALUES('expenses.view'),('expenses.create'),('expenses.edit')) p(permission)
  WHERE r.business_id=b AND r.code IN ('legacy_admin','legacy_staff') ON CONFLICT DO NOTHING;

  PERFORM set_config('request.jwt.claims',json_build_object('sub',owner_id,'role','authenticated')::text,true);
  INSERT INTO public.branches(business_id,code,name) VALUES(b,'MAIN','Main') RETURNING id INTO br;
  INSERT INTO public.financial_periods(business_id,name,start_date,end_date) VALUES(b,'Open',current_date-30,current_date+30) RETURNING id INTO per;
  INSERT INTO public.branch_memberships(business_id,branch_id,user_id,granted_by)
  VALUES(b,br,owner_id,owner_id),(b,br,requester_id,owner_id),(b,br,reviewer_id,owner_id);
  SET LOCAL ROLE authenticated;
  bank_id:=public.create_payment_account(b,br,per,gen_random_uuid(),'Vehicle Test Bank','bank',0,current_date);
  INSERT INTO public.vehicle_records(business_id,branch_id,registration_number,make_model,created_by)
  VALUES(b,br,'BA 2 PA 9998','Approval Test Vehicle',owner_id) RETURNING id INTO vehicle_id;
  INSERT INTO public.vehicle_activity_logs(business_id,vehicle_id,activity_type,activity_date,amount,description,created_by)
  VALUES(b,vehicle_id,'fuel',current_date,2000,'Initial fuel',owner_id) RETURNING id INTO activity_id;
  INSERT INTO public.vehicle_loans(business_id,vehicle_id,lender,principal,annual_interest_rate,start_date,emi_amount,disbursement_method,created_by)
  VALUES(b,vehicle_id,'Test Lender',100000,10,current_date,5000,'direct_to_seller',owner_id) RETURNING id INTO loan_id;
  INSERT INTO public.vehicle_loans(business_id,vehicle_id,lender,principal,annual_interest_rate,start_date,emi_amount,disbursement_method,created_by)
  VALUES(b,vehicle_id,'Loan Without EMI',50000,8,current_date,2500,'direct_to_seller',owner_id) RETURNING id INTO loan_no_payments;
  INSERT INTO public.vehicle_loan_payments(business_id,loan_id,payment_date,amount,principal_component,interest_component,created_by)
  VALUES(b,loan_id,current_date,5000,4500,500,owner_id) RETURNING id INTO emi_id;

  RESET ROLE;
  UPDATE public.record_change_action_registry SET is_active=true
  WHERE domain_code='vehicle_financials' AND action_code IN
    ('activity_edit','activity_void','loan_edit','loan_void','emi_edit','emi_void');
  ASSERT (SELECT count(*) FROM public.record_change_action_registry WHERE domain_code='vehicle_financials' AND is_active)=6,
    'All six staged vehicle financial actions are active inside this isolated test transaction';
  SET LOCAL ROLE authenticated;

  PERFORM set_config('request.jwt.claims',json_build_object('sub',requester_id,'role','authenticated')::text,true);
  request_id:=public.request_vehicle_financial_record_change(
    b,'activity',activity_id,'edit',jsonb_build_object('amount',2500,'description','Corrected fuel amount'),
    'Correct the recorded fuel amount','vehicle-activity-edit-01');
  ASSERT public.can_read_record_change_request(request_id),'Requester can read own financial change request';
  ASSERT (SELECT source_snapshot->>'amount' FROM public.record_change_requests WHERE id=request_id)='2000.00',
    'Before snapshot is immutable';
  PERFORM set_config('request.jwt.claims',json_build_object('sub',reviewer_id,'role','authenticated')::text,true);
  decision_id:=public.decide_record_change_request(request_id,'approved','Verified receipt amount');
  execution_id:=public.execute_vehicle_financial_record_change(request_id,'vehicle-financial-exec-01');
  ASSERT (SELECT outcome FROM public.record_change_executions WHERE id=execution_id)='executed',
    'Approved unposted activity edit executes';
  ASSERT (SELECT amount FROM public.vehicle_activity_logs WHERE id=activity_id)=2500,
    'Approved activity edit updates amount';

  PERFORM set_config('request.jwt.claims',json_build_object('sub',requester_id,'role','authenticated')::text,true);
  request_id:=public.request_vehicle_financial_record_change(
    b,'emi',emi_id,'edit',jsonb_build_object('amount',5200,'principal_component',4700,'interest_component',500),
    'Correct the EMI split','vehicle-emi-edit-01');
  PERFORM set_config('request.jwt.claims',json_build_object('sub',reviewer_id,'role','authenticated')::text,true);
  PERFORM public.decide_record_change_request(request_id,'approved','Verified lender statement');
  execution_id:=public.execute_vehicle_financial_record_change(request_id,'vehicle-financial-exec-02');
  ASSERT (SELECT outcome FROM public.record_change_executions WHERE id=execution_id)='executed',
    'Approved unposted EMI edit executes';
  ASSERT (SELECT amount FROM public.vehicle_loan_payments WHERE id=emi_id)=5200,
    'Approved EMI edit updates amount and components';

  PERFORM set_config('request.jwt.claims',json_build_object('sub',requester_id,'role','authenticated')::text,true);
  request_id:=public.request_vehicle_financial_record_change(
    b,'loan',loan_no_payments,'edit',jsonb_build_object('emi_amount',2600),
    'Correct the scheduled EMI amount','vehicle-loan-edit-01');
  PERFORM set_config('request.jwt.claims',json_build_object('sub',reviewer_id,'role','authenticated')::text,true);
  PERFORM public.decide_record_change_request(request_id,'approved','Verified loan schedule');
  execution_id:=public.execute_vehicle_financial_record_change(request_id,'vehicle-financial-exec-03');
  ASSERT (SELECT outcome FROM public.record_change_executions WHERE id=execution_id)='executed',
    'Approved unposted loan edit executes';
  ASSERT (SELECT emi_amount FROM public.vehicle_loans WHERE id=loan_no_payments)=2600,
    'Approved loan edit updates EMI schedule';

  PERFORM set_config('request.jwt.claims',json_build_object('sub',requester_id,'role','authenticated')::text,true);
  request_id:=public.request_vehicle_financial_record_change(
    b,'activity',activity_id,'delete',NULL,'Void duplicate unposted activity','vehicle-activity-void-01');
  PERFORM set_config('request.jwt.claims',json_build_object('sub',reviewer_id,'role','authenticated')::text,true);
  PERFORM public.decide_record_change_request(request_id,'approved','Confirmed duplicate entry');
  execution_id:=public.execute_vehicle_financial_record_change(request_id,'vehicle-financial-exec-04');
  ASSERT (SELECT outcome FROM public.record_change_executions WHERE id=execution_id)='executed',
    'Approved unposted activity void executes';
  ASSERT (SELECT record_status FROM public.vehicle_activity_logs WHERE id=activity_id)='voided',
    'Voiding is soft and retains the source row';

  -- Once an activity has a voucher link, even an approved edit request is refused.
  -- This fixture uses a posted record created in the separate accounting integration test.
  INSERT INTO public.vehicle_activity_logs(business_id,vehicle_id,activity_type,activity_date,amount,description,created_by)
  VALUES(b,vehicle_id,'fuel',current_date,100,'Posted record fixture',owner_id) RETURNING id INTO activity_id;
  voucher_id:=public.post_vehicle_activity_voucher(b,activity_id,bank_id);
  ASSERT EXISTS(SELECT 1 FROM public.vehicle_accounting_links WHERE vehicle_accounting_links.activity_id=activity_id AND vehicle_accounting_links.voucher_id=voucher_id),
    'Posted activity fixture has a real accounting voucher link';
  PERFORM set_config('request.jwt.claims',json_build_object('sub',requester_id,'role','authenticated')::text,true);
  denied:=false;
  BEGIN
    PERFORM public.request_vehicle_financial_record_change(
      b,'activity',activity_id,'edit',jsonb_build_object('amount',150),
      'Correct posted amount','vehicle-activity-posted-01');
  EXCEPTION WHEN OTHERS THEN denied:=true;
  END;
  ASSERT denied,'Voucher-linked activity corrections are blocked until reversal/replacement workflow is installed';

  ASSERT NOT has_table_privilege('authenticated','public.vehicle_activity_logs','UPDATE'),
    'Activity direct updates remain denied';
  ASSERT NOT has_table_privilege('authenticated','public.vehicle_activity_logs','DELETE'),
    'Activity direct deletes remain denied';
  ASSERT NOT has_table_privilege('authenticated','public.vehicle_loans','UPDATE'),
    'Loan direct updates remain denied';
  ASSERT NOT has_table_privilege('authenticated','public.vehicle_loan_payments','UPDATE'),
    'EMI direct updates remain denied';
  ASSERT NOT has_table_privilege('authenticated','public.vehicle_loan_payments','DELETE'),
    'EMI direct deletes remain denied';
END
$test$;
ROLLBACK;
\\echo VEHICLE FINANCIAL RECORD CHANGE APPROVAL TESTS PASSED
