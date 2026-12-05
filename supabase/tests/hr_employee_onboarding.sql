-- Isolated disposable PostgreSQL only. All synthetic users, memberships and HR records roll back.
-- Verifies HR confirmation, password-gated acceptance, future-date access hold and idempotent activation.
BEGIN;
DO $tests$
DECLARE
  owner_id uuid := gen_random_uuid();
  employee_id uuid := gen_random_uuid();
  no_password_id uuid := gen_random_uuid();
  -- The Auraluxe workspace guard recognises this canonical ID; this synthetic row exists only in the disposable CI database and is rolled back.
  v_business_id uuid := 'c0f0ed15-97e4-4859-ac8f-a2d4e81f5b01';
  v_branch_id uuid;
  draft_id uuid;
  no_password_draft_id uuid;
  invite_id uuid;
  reissued_invite_id uuid;
  no_password_invite_id uuid;
  standard_invite_id uuid;
  v_status text;
  v_joining_date date;
  v_activated integer;
  v_count integer;
BEGIN
  ASSERT EXISTS (
    SELECT 1 FROM cron.job
    WHERE jobname='hr_employee_onboarding_activation' AND schedule='*/5 * * * *' AND active
  ), 'joining-date activation is scheduled every five minutes';
  ASSERT EXISTS (
    SELECT 1 FROM cron.job
    WHERE jobname='hr_employee_onboarding_history_cleanup' AND schedule='0 3 * * *' AND active
  ), 'onboarding cron history is retained for a bounded period';
  ASSERT NOT has_table_privilege('authenticated','public.hr_employee_drafts','UPDATE'),
    'Authenticated users cannot directly update HR onboarding lifecycle state';
  ASSERT NOT has_column_privilege('authenticated','public.hr_employee_drafts','onboarding_status','INSERT'),
    'Authenticated users cannot set onboarding status during direct draft insertion';
  ASSERT NOT has_column_privilege('authenticated','public.hr_employee_drafts','accepted_user_id','INSERT'),
    'Authenticated users cannot self-assign an accepted user identity';
  ASSERT has_column_privilege('authenticated','public.hr_employee_drafts','profile_status','INSERT'),
    'Legacy draft creation remains compatible with the profile_status field';

  INSERT INTO auth.users(id,email,phone,email_confirmed_at,phone_confirmed_at,encrypted_password,raw_user_meta_data,created_at,updated_at)
  VALUES
    (owner_id,'onboarding-owner+'||owner_id||'@example.invalid',NULL,now(),NULL,'owner-test-hash','{}'::jsonb,now(),now()),
    (employee_id,'new-employee+'||employee_id||'@example.invalid','9841000001',now(),NULL,'employee-test-hash','{}'::jsonb,now(),now()),
    (no_password_id,'no-password+'||no_password_id||'@example.invalid','9841000002',now(),now(),'','{}'::jsonb,now(),now());

  INSERT INTO public.businesses(id,name,created_by)
  VALUES(v_business_id,'Synthetic HR onboarding test',owner_id);
  INSERT INTO public.branches(business_id,code,name)
  VALUES(v_business_id,'ONB','Onboarding test branch')
  RETURNING id INTO v_branch_id;

  INSERT INTO public.business_memberships(business_id,user_id,role_code,status)
  VALUES(v_business_id,owner_id,'owner','active');
  INSERT INTO public.branch_memberships(business_id,branch_id,user_id,granted_by)
  VALUES(v_business_id,v_branch_id,owner_id,owner_id);

  -- The legacy insert permission remains usable, but lifecycle states cannot be forged.
  SET LOCAL ROLE authenticated;
  PERFORM set_config('request.jwt.claims',json_build_object('sub',owner_id,'role','authenticated')::text,true);
  INSERT INTO public.hr_employee_drafts(
    business_id,branch_id,employee_number,full_name,email,phone,joining_date,
    designation,profile_status,created_by
  ) VALUES (
    v_business_id,v_branch_id,'LEGACY-01','Legacy Draft Employee','legacy-draft@example.invalid',
    '9841000098',current_date,'Sales Associate','draft',owner_id
  );
  BEGIN
    INSERT INTO public.hr_employee_drafts(
      business_id,branch_id,employee_number,full_name,email,phone,joining_date,
      designation,profile_status,created_by
    ) VALUES (
      v_business_id,v_branch_id,'FORGED-01','Forged Employee','forged@example.invalid',
      '9841000099',current_date,'Sales Associate','linked',owner_id
    );
    RAISE EXCEPTION 'Client unexpectedly forged a linked HR profile';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;
  RESET ROLE;

  INSERT INTO public.hr_employee_drafts(
    business_id,branch_id,employee_number,full_name,email,phone,department,designation,
    joining_date,job_title,employment_type,created_by
  ) VALUES (
    v_business_id,v_branch_id,'HRON-001','New Employee',
    'new-employee+'||employee_id||'@example.invalid','9841000001','Store Operations',
    'Store Manager',current_date+2,'manager','full_time',owner_id
  ) RETURNING id INTO draft_id;

  INSERT INTO public.hr_employee_drafts(
    business_id,branch_id,employee_number,full_name,email,phone,department,designation,
    joining_date,job_title,employment_type,created_by
  ) VALUES (
    v_business_id,v_branch_id,'HRON-002','No Password Employee',
    'no-password+'||no_password_id||'@example.invalid','9841000002','Store Operations',
    'Store Assistant',current_date-1,'entry_person','full_time',owner_id
  ) RETURNING id INTO no_password_draft_id;

  -- HR confirmation and invitation creation must be performed by an authorised administrator.
  SET LOCAL ROLE authenticated;
  PERFORM set_config('request.jwt.claims',json_build_object('sub',owner_id,'role','authenticated')::text,true);
  invite_id:=public.create_hr_employee_invitation(draft_id,repeat('a',64),now()+interval '7 days','HR onboarding test');
  reissued_invite_id:=public.create_hr_employee_invitation(draft_id,repeat('c',64),now()+interval '7 days','HR onboarding reissued test');
  no_password_invite_id:=public.create_hr_employee_invitation(no_password_draft_id,repeat('b',64),now()+interval '7 days','Password gate test');
  ASSERT public.preview_hr_employee_invitation(repeat('a',64)) IS FALSE,'reissued HR invitation invalidates the old link';
  ASSERT public.preview_hr_employee_invitation(repeat('c',64)) IS TRUE,'HR invitation preview identifies the latest onboarding link';
  ASSERT public.preview_hr_employee_invitation(repeat('z',64)) IS FALSE,'unknown token is not identified as an HR invitation';
  RESET ROLE;

  SELECT onboarding_status INTO v_status FROM public.hr_employee_drafts WHERE id=draft_id;
  ASSERT v_status='invited','HR confirmation creates an invited onboarding state';
  ASSERT EXISTS (SELECT 1 FROM public.team_invitations WHERE id=invite_id AND revoked_at IS NOT NULL),
    'reissuing an unused invitation revokes the old link';

  -- HR employee accepts with a verified email and password; no mobile number or SMS verification is required.
  SET LOCAL ROLE authenticated;
  PERFORM set_config('request.jwt.claims',json_build_object('sub',employee_id,'role','authenticated')::text,true);
  ASSERT public.accept_hr_employee_invitation(repeat('c',64))=v_business_id,'email-verified employee accepts the latest HR invitation without SMS';
  SELECT onboarding_status,joining_date INTO v_status,v_joining_date
    FROM public.hr_get_my_onboarding_status();
  ASSERT v_status='accepted' AND v_joining_date=current_date+2,'future joining date remains scheduled';
  SELECT count(*) INTO v_count FROM public.business_memberships
    WHERE business_id=v_business_id AND user_id=employee_id;
  ASSERT v_count=0,'future employee receives no early business membership';
  SELECT count(*) INTO v_count FROM public.hr_employee_records
    WHERE business_id=v_business_id AND user_id=employee_id;
  ASSERT v_count=0,'future employee is not yet in the active HR directory';
  RESET ROLE;

  -- A verified user without a password cannot accept the invitation.
  SET LOCAL ROLE authenticated;
  PERFORM set_config('request.jwt.claims',json_build_object('sub',no_password_id,'role','authenticated')::text,true);
  BEGIN
    PERFORM public.accept_hr_employee_invitation(repeat('b',64));
    RAISE EXCEPTION 'Passwordless employee unexpectedly accepted the invitation';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;
  RESET ROLE;
  SELECT onboarding_status INTO v_status FROM public.hr_employee_drafts WHERE id=no_password_draft_id;
  ASSERT v_status='invited','passwordless HR acceptance leaves the invitation pending';

  -- The HR-specific acceptor must fall through for ordinary invitations; the old path remains passwordless.
  SET LOCAL ROLE authenticated;
  PERFORM set_config('request.jwt.claims',json_build_object('sub',owner_id,'role','authenticated')::text,true);
  standard_invite_id:=public.create_team_invitation(
    v_business_id,v_branch_id,'staff','entry_person','{}'::text[],
    'no-password+'||no_password_id||'@example.invalid','9841000002',
    repeat('d',64),now()+interval '7 days',1,'Standard invitation regression'
  );
  RESET ROLE;

  SET LOCAL ROLE authenticated;
  PERFORM set_config('request.jwt.claims',json_build_object('sub',no_password_id,'role','authenticated')::text,true);
  BEGIN
    PERFORM public.accept_hr_employee_invitation(repeat('d',64));
    RAISE EXCEPTION 'Standard invitation was incorrectly classified as HR';
  EXCEPTION WHEN SQLSTATE 'P0002' THEN
    NULL;
  END;
  ASSERT public.accept_team_invitation(repeat('d',64))=v_business_id,
    'standard invitation acceptance remains compatible without a password';
  RESET ROLE;

  -- Simulate the joining date arriving; the database scheduler invokes the same idempotent function.
  UPDATE public.hr_employee_drafts SET joining_date=current_date-1 WHERE id=draft_id;
  SELECT public.hr_activate_due_employee_onboarding() INTO v_activated;
  ASSERT v_activated=1,'due employee activates once';
  ASSERT EXISTS(
    SELECT 1 FROM public.business_memberships
    WHERE business_id=v_business_id AND user_id=employee_id AND role_code='staff' AND status='active'
  ),'authority role is provisioned independently of position';
  ASSERT EXISTS(
    SELECT 1 FROM public.business_memberships
    WHERE business_id=v_business_id AND user_id=employee_id AND job_title='manager'
  ),'assigned position is preserved separately from authority role';
  ASSERT EXISTS(
    SELECT 1 FROM public.branch_memberships
    WHERE business_id=v_business_id AND branch_id=v_branch_id AND user_id=employee_id
  ),'only the assigned branch is granted';
  ASSERT EXISTS(
    SELECT 1 FROM public.hr_employee_records
    WHERE business_id=v_business_id AND user_id=employee_id
      AND employee_number='HRON-001' AND employment_status='active'
  ),'employee HR record is created at activation';
  SELECT onboarding_status INTO v_status FROM public.hr_employee_drafts WHERE id=draft_id;
  ASSERT v_status='active','draft is marked active after provisioning';

  SELECT public.hr_activate_due_employee_onboarding() INTO v_activated;
  ASSERT v_activated=0,'repeated scheduled runs do not duplicate membership or HR records';

  RAISE NOTICE 'HR_EMPLOYEE_ONBOARDING_TESTS_PASSED';
END;
$tests$;
ROLLBACK;
