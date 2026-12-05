-- 0199: switch HR employee invitation acceptance to verified email + employee password.
-- Ordinary team invitations retain their existing email-and-mobile verification path.
-- HR acceptance records email verification only, so the audit column must allow NULL for this path.
ALTER TABLE public.team_invitation_uses ALTER COLUMN phone_verified_at DROP NOT NULL;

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
