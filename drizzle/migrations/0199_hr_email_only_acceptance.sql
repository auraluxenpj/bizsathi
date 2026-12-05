-- 0199: switch HR employee invitation acceptance to verified email + employee password.
-- Ordinary team invitations retain their existing email-and-mobile verification path.
-- HR acceptance records email verification only, so the audit column must allow NULL for this path.
ALTER TABLE public.team_invitation_uses ALTER COLUMN phone_verified_at DROP NOT NULL;

-- Keep activation gated by confirmed email, employee password, HR confirmation and joining date; mobile remains contact-only.
CREATE OR REPLACE FUNCTION public.hr_activate_due_employee_onboarding()
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth
AS $$
DECLARE
  r record;
  activated integer := 0;
  nepal_today date := (now() AT TIME ZONE 'Asia/Kathmandu')::date;
  v_sqlstate text;
BEGIN
  FOR r IN
    SELECT d.id AS draft_id,d.business_id,d.branch_id,d.employee_number,d.full_name,
      d.department,d.designation,d.employment_type,d.joining_date,d.responsibilities,d.created_by,
      d.confirmed_by,d.accepted_user_id,i.role_code,i.job_title,i.invited_by
    FROM public.hr_employee_drafts d
    JOIN public.team_invitations i ON i.hr_employee_draft_id=d.id
    JOIN public.team_invitation_uses u ON u.invitation_id=i.id AND u.user_id=d.accepted_user_id
    JOIN auth.users au ON au.id=d.accepted_user_id
    WHERE d.onboarding_status='accepted'
      AND d.joining_date<=nepal_today
      AND d.confirmed_by IS NOT NULL
      AND d.confirmed_at IS NOT NULL
      AND i.revoked_at IS NULL
      AND au.email_confirmed_at IS NOT NULL
      AND lower(au.email)=lower(i.invitee_email)
      AND lower(d.email)=lower(i.invitee_email)
      AND public.normalize_member_mobile(d.phone)=i.invitee_mobile
      AND d.authority_role_code=i.role_code
      AND d.job_title=i.job_title
      AND COALESCE(au.encrypted_password,'')<>''
    ORDER BY d.joining_date,d.created_at
    FOR UPDATE OF d SKIP LOCKED
  LOOP
    IF NOT EXISTS (
      SELECT 1 FROM public.branches b
      WHERE b.business_id=r.business_id AND b.id=r.branch_id AND b.is_active
    ) THEN
      UPDATE public.hr_employee_drafts
        SET onboarding_status='blocked',updated_at=now()
      WHERE id=r.draft_id;
      INSERT INTO public.audit_logs(business_id,actor_id,action,entity_table,entity_id,new_data)
      VALUES (r.business_id,NULL,'hr.employee.activation_blocked','hr_employee_drafts',r.draft_id::text,
        jsonb_build_object('reason','assigned_branch_inactive','branch_id',r.branch_id));
      CONTINUE;
    END IF;

    IF EXISTS (
      SELECT 1 FROM public.business_memberships m
      WHERE m.business_id=r.business_id AND m.user_id=r.accepted_user_id
    ) OR EXISTS (
      SELECT 1 FROM public.hr_employee_records e
      WHERE e.business_id=r.business_id AND e.user_id=r.accepted_user_id
    ) THEN
      UPDATE public.hr_employee_drafts
        SET onboarding_status='blocked',updated_at=now()
      WHERE id=r.draft_id;
      INSERT INTO public.audit_logs(business_id,actor_id,action,entity_table,entity_id,new_data)
      VALUES (r.business_id,NULL,'hr.employee.activation_blocked','hr_employee_drafts',r.draft_id::text,
        jsonb_build_object('reason','existing_membership_or_employee_record','user_id',r.accepted_user_id));
      CONTINUE;
    END IF;

    BEGIN
      UPDATE public.profiles SET full_name=COALESCE(NULLIF(btrim(full_name),''),r.full_name),updated_at=now() WHERE id=r.accepted_user_id;

      INSERT INTO public.business_memberships(business_id,user_id,role_code,status,invited_by,job_title)
      VALUES (r.business_id,r.accepted_user_id,r.role_code,'active',r.invited_by,r.job_title);

      INSERT INTO public.branch_memberships(business_id,branch_id,user_id,granted_by)
      VALUES (r.business_id,r.branch_id,r.accepted_user_id,r.invited_by);

      INSERT INTO public.hr_employee_records(
        business_id,user_id,branch_id,employee_number,department,designation,employment_type,
        joining_date,employment_status,responsibilities,created_by
      ) VALUES (
        r.business_id,r.accepted_user_id,r.branch_id,r.employee_number,r.department,r.designation,
        r.employment_type,r.joining_date,'active',COALESCE(r.responsibilities,'{}'),r.created_by
      );

      UPDATE public.hr_employee_drafts
        SET onboarding_status='active',profile_status='linked',activated_at=now(),updated_at=now()
      WHERE id=r.draft_id;

      INSERT INTO public.audit_logs(business_id,actor_id,action,entity_table,entity_id,new_data)
      VALUES (r.business_id,NULL,'hr.employee.access_activated','hr_employee_drafts',r.draft_id::text,
        jsonb_build_object('user_id',r.accepted_user_id,'joining_date',r.joining_date,'branch_id',r.branch_id,'job_title',r.job_title,'role_code',r.role_code));
      activated := activated+1;
    EXCEPTION WHEN OTHERS THEN
      GET STACKED DIAGNOSTICS v_sqlstate = RETURNED_SQLSTATE;
      UPDATE public.hr_employee_drafts
        SET onboarding_status='blocked',updated_at=now()
      WHERE id=r.draft_id;
      INSERT INTO public.audit_logs(business_id,actor_id,action,entity_table,entity_id,new_data)
      VALUES (r.business_id,NULL,'hr.employee.activation_blocked','hr_employee_drafts',r.draft_id::text,
        jsonb_build_object('reason','provisioning_error','sqlstate',v_sqlstate));
    END;
  END LOOP;

  RETURN activated;
END;
$$;
REVOKE ALL ON FUNCTION public.hr_activate_due_employee_onboarding() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.hr_activate_due_employee_onboarding() TO service_role;

CREATE OR REPLACE FUNCTION public.accept_hr_employee_invitation(_token_hash text)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $function$
DECLARE
  actor uuid := auth.uid();
  i public.team_invitations;
  au record;
  d public.hr_employee_drafts;
BEGIN
  IF actor IS NULL THEN RAISE EXCEPTION 'Authentication required' USING ERRCODE='42501'; END IF;
  SELECT email,email_confirmed_at,encrypted_password
    INTO au FROM auth.users WHERE id=actor;

  SELECT * INTO i FROM public.team_invitations WHERE token_hash=_token_hash FOR UPDATE;
  IF i.id IS NULL OR i.revoked_at IS NOT NULL OR i.expires_at<=now()
     OR i.use_count>=i.max_uses OR i.invited_by=actor THEN
    RAISE EXCEPTION 'Invitation unavailable for this account' USING ERRCODE='42501';
  END IF;
  IF i.hr_employee_draft_id IS NULL THEN
    RAISE EXCEPTION 'This is not an HR employee invitation' USING ERRCODE='P0002';
  END IF;

  IF au.email_confirmed_at IS NULL OR COALESCE(au.encrypted_password,'')='' THEN
    RAISE EXCEPTION 'Verify your email and set a password before accepting' USING ERRCODE='42501';
  END IF;
  IF i.invitee_email IS NULL OR lower(au.email) IS DISTINCT FROM i.invitee_email
     OR i.invitee_mobile IS NULL THEN
    RAISE EXCEPTION 'Invitation unavailable for this account' USING ERRCODE='42501';
  END IF;
  IF EXISTS (SELECT 1 FROM public.team_invitation_uses WHERE invitation_id=i.id AND user_id=actor) THEN
    RAISE EXCEPTION 'Invitation unavailable for this account' USING ERRCODE='42501';
  END IF;

  IF NOT public.platform_owner_check(i.invited_by) THEN
    PERFORM 1 FROM public.business_memberships
    WHERE business_id=i.business_id AND user_id=i.invited_by AND status='active'
    FOR SHARE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Invitation no longer authorized' USING ERRCODE='42501'; END IF;
    IF COALESCE(public.business_role_rank(i.business_id,i.invited_by),0)<80 THEN
      PERFORM 1 FROM public.delegation_grants
      WHERE business_id=i.business_id AND branch_id=i.branch_id
        AND manager_user_id=i.invited_by AND revoked_at IS NULL
        AND can_invite AND i.role_code=ANY(allowed_role_codes)
      FOR SHARE;
      IF NOT FOUND THEN RAISE EXCEPTION 'Invitation no longer authorized' USING ERRCODE='42501'; END IF;
      PERFORM 1 FROM public.branch_memberships
      WHERE business_id=i.business_id AND branch_id=i.branch_id AND user_id=i.invited_by
      FOR SHARE;
      IF NOT FOUND THEN RAISE EXCEPTION 'Invitation no longer authorized' USING ERRCODE='42501'; END IF;
    END IF;
  END IF;
  IF NOT public.team_invite_authority(i.invited_by,i.business_id,i.branch_id,i.role_code) THEN
    RAISE EXCEPTION 'Invitation no longer authorized' USING ERRCODE='42501';
  END IF;

  SELECT * INTO d FROM public.hr_employee_drafts
  WHERE id=i.hr_employee_draft_id FOR UPDATE;
  IF d.id IS NULL OR d.onboarding_status<>'invited' OR d.confirmed_at IS NULL
     OR d.confirmed_by IS NULL OR d.joining_date IS NULL
     OR d.business_id<>i.business_id OR d.branch_id<>i.branch_id
     OR lower(d.email) IS DISTINCT FROM i.invitee_email
     OR public.normalize_member_mobile(d.phone) IS DISTINCT FROM i.invitee_mobile
     OR d.authority_role_code IS DISTINCT FROM i.role_code
     OR d.job_title IS DISTINCT FROM i.job_title THEN
    RAISE EXCEPTION 'This employee invitation is no longer available' USING ERRCODE='42501';
  END IF;
  IF EXISTS (SELECT 1 FROM public.business_memberships WHERE business_id=i.business_id AND user_id=actor)
     OR EXISTS (SELECT 1 FROM public.hr_employee_records WHERE business_id=i.business_id AND user_id=actor) THEN
    RAISE EXCEPTION 'An existing business account must be reviewed by HR before this invitation can be accepted' USING ERRCODE='42501';
  END IF;

  UPDATE public.hr_employee_drafts
    SET onboarding_status='accepted',accepted_user_id=actor,accepted_at=now(),updated_at=now()
  WHERE id=d.id;

  INSERT INTO public.team_invitation_uses
    (invitation_id,business_id,user_id,email_verified_at,phone_verified_at)
  VALUES(i.id,i.business_id,actor,au.email_confirmed_at,NULL);
  UPDATE public.team_invitations SET use_count=use_count+1 WHERE id=i.id;

  INSERT INTO public.audit_logs(business_id,actor_id,action,entity_table,entity_id,new_data)
  VALUES(i.business_id,actor,'team_invite.accept','team_invitations',i.id::text,
    jsonb_build_object('branch',i.branch_id,'position',i.job_title,'hr_onboarding',true));

  IF d.joining_date<=(now() AT TIME ZONE 'Asia/Kathmandu')::date THEN
    PERFORM public.hr_activate_due_employee_onboarding();
  END IF;
  RETURN i.business_id;
END;
$function$;
REVOKE ALL ON FUNCTION public.accept_hr_employee_invitation(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.accept_hr_employee_invitation(text) TO authenticated, service_role;
