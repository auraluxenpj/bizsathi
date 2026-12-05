-- 0197: secure HR employee onboarding, password-required acceptance and joining-date activation.
-- Backward-compatible for existing non-HR team invitations.
ALTER TABLE public.hr_employee_drafts
  ADD COLUMN IF NOT EXISTS job_title text,
  ADD COLUMN IF NOT EXISTS authority_role_code text NOT NULL DEFAULT 'staff',
  ADD COLUMN IF NOT EXISTS employment_type text NOT NULL DEFAULT 'full_time',
  ADD COLUMN IF NOT EXISTS onboarding_status text NOT NULL DEFAULT 'draft',
  ADD COLUMN IF NOT EXISTS confirmed_by uuid REFERENCES public.profiles(id) ON DELETE RESTRICT,
  ADD COLUMN IF NOT EXISTS confirmed_at timestamptz,
  ADD COLUMN IF NOT EXISTS accepted_user_id uuid REFERENCES auth.users(id) ON DELETE RESTRICT,
  ADD COLUMN IF NOT EXISTS accepted_at timestamptz,
  ADD COLUMN IF NOT EXISTS activated_at timestamptz;

ALTER TABLE public.hr_employee_drafts
  DROP CONSTRAINT IF EXISTS hr_employee_drafts_job_title_check,
  ADD CONSTRAINT hr_employee_drafts_job_title_check
    CHECK (job_title IS NULL OR job_title IN ('partner','manager','branch_manager','accountant','department_manager','sales_person','stock_manager','entry_person')),
  DROP CONSTRAINT IF EXISTS hr_employee_drafts_authority_role_check,
  ADD CONSTRAINT hr_employee_drafts_authority_role_check
    CHECK (authority_role_code IN ('admin','accountant','branch_manager','staff','viewer')),
  DROP CONSTRAINT IF EXISTS hr_employee_drafts_employment_type_check,
  ADD CONSTRAINT hr_employee_drafts_employment_type_check
    CHECK (employment_type IN ('full_time','part_time','contract','temporary','intern')),
  DROP CONSTRAINT IF EXISTS hr_employee_drafts_onboarding_status_check,
  ADD CONSTRAINT hr_employee_drafts_onboarding_status_check
    CHECK (onboarding_status IN ('draft','invited','accepted','active','revoked','blocked','archived'));

ALTER TABLE public.team_invitations
  ADD COLUMN IF NOT EXISTS hr_employee_draft_id uuid
    REFERENCES public.hr_employee_drafts(id) ON DELETE RESTRICT;

CREATE INDEX IF NOT EXISTS hr_employee_drafts_onboarding_due_idx
  ON public.hr_employee_drafts(onboarding_status, joining_date)
  WHERE onboarding_status IN ('accepted','invited');
CREATE INDEX IF NOT EXISTS team_invitations_hr_employee_draft_idx
  ON public.team_invitations(hr_employee_draft_id)
  WHERE hr_employee_draft_id IS NOT NULL;
CREATE UNIQUE INDEX IF NOT EXISTS hr_employee_drafts_accepted_user_unique
  ON public.hr_employee_drafts(business_id, accepted_user_id)
  WHERE accepted_user_id IS NOT NULL;
CREATE UNIQUE INDEX IF NOT EXISTS hr_employee_drafts_active_email_unique
  ON public.hr_employee_drafts(business_id, lower(email))
  WHERE email IS NOT NULL AND onboarding_status IN ('draft','invited','accepted','active');

-- The browser may create and read drafts, but lifecycle transitions are RPC-only.
REVOKE UPDATE ON public.hr_employee_drafts FROM PUBLIC, anon, authenticated;
REVOKE INSERT ON public.hr_employee_drafts FROM PUBLIC, anon, authenticated;
GRANT INSERT (business_id,branch_id,employee_number,full_name,email,phone,department,designation,joining_date,job_title,authority_role_code,employment_type,responsibilities,profile_status,created_by)
  ON public.hr_employee_drafts TO authenticated;
DROP POLICY IF EXISTS hr_employee_drafts_update ON public.hr_employee_drafts;

-- Keep the legacy draft insert compatible while preventing client-side lifecycle forgery.
CREATE OR REPLACE FUNCTION public.guard_hr_employee_draft_insert()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public
AS $guard$
BEGIN
  IF current_user IN ('authenticated','anon') AND (
    NEW.profile_status IS DISTINCT FROM 'draft'
    OR NEW.onboarding_status IS DISTINCT FROM 'draft'
    OR NEW.confirmed_by IS NOT NULL OR NEW.confirmed_at IS NOT NULL
    OR NEW.accepted_user_id IS NOT NULL OR NEW.accepted_at IS NOT NULL
    OR NEW.activated_at IS NOT NULL
  ) THEN
    RAISE EXCEPTION 'HR onboarding lifecycle fields are managed by secure HR actions'
      USING ERRCODE='42501';
  END IF;
  RETURN NEW;
END;
$guard$;
REVOKE ALL ON FUNCTION public.guard_hr_employee_draft_insert() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.guard_hr_employee_draft_insert() TO authenticated;
CREATE TRIGGER hr_employee_draft_insert_lifecycle_guard
  BEFORE INSERT ON public.hr_employee_drafts
  FOR EACH ROW EXECUTE FUNCTION public.guard_hr_employee_draft_insert();

CREATE OR REPLACE FUNCTION public.create_hr_employee_invitation(
  _draft_id uuid,
  _token_hash text,
  _expires_at timestamptz,
  _label text DEFAULT NULL
) RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  actor uuid := auth.uid();
  d public.hr_employee_drafts;
  role_code text;
  invitation_id uuid;
  revoked_invitation_ids uuid[] := '{}'::uuid[];
  invitation_expires_at timestamptz;
BEGIN
  IF actor IS NULL OR NOT public.hr_is_manager((SELECT business_id FROM public.hr_employee_drafts WHERE id=_draft_id)) THEN
    RAISE EXCEPTION 'HR administrator access is required' USING ERRCODE='42501';
  END IF;

  SELECT * INTO d FROM public.hr_employee_drafts WHERE id=_draft_id FOR UPDATE;
  IF d.id IS NULL OR d.onboarding_status NOT IN ('draft','revoked','invited') OR d.profile_status='archived' THEN
    RAISE EXCEPTION 'This draft is not available for confirmation and invitation';
  END IF;
  IF d.branch_id IS NULL OR d.joining_date IS NULL OR d.email IS NULL OR d.phone IS NULL OR d.job_title IS NULL THEN
    RAISE EXCEPTION 'Branch, joining date, email, mobile and position are required before confirming this employee';
  END IF;
  IF d.joining_date>(now() AT TIME ZONE 'Asia/Kathmandu')::date+23 THEN
    RAISE EXCEPTION 'Send the employee invitation within 23 days of the joining date';
  END IF;
  invitation_expires_at := GREATEST(_expires_at, ((d.joining_date+7)::timestamp AT TIME ZONE 'Asia/Kathmandu'));
  IF NOT EXISTS (
    SELECT 1 FROM public.branches b
    WHERE b.business_id=d.business_id AND b.id=d.branch_id AND b.is_active
  ) THEN
    RAISE EXCEPTION 'The selected branch is not active';
  END IF;
  IF d.authority_role_code IS NULL OR d.authority_role_code='owner' THEN
    RAISE EXCEPTION 'Choose a valid authority role for this employee';
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.hr_employee_drafts other
    WHERE other.business_id=d.business_id AND other.id<>d.id
      AND lower(other.email)=lower(d.email)
      AND other.onboarding_status IN ('draft','invited','accepted','active')
  ) THEN
    RAISE EXCEPTION 'Another active HR profile already uses this employee email';
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.hr_employee_drafts other
    WHERE other.business_id=d.business_id AND other.id<>d.id
      AND public.normalize_member_mobile(other.phone)=public.normalize_member_mobile(d.phone)
      AND other.phone IS NOT NULL
      AND other.onboarding_status IN ('draft','invited','accepted','active')
  ) THEN
    RAISE EXCEPTION 'Another active HR profile already uses this employee mobile number';
  END IF;
  -- Reissuing is allowed only while the prior invitation remains unused; revoke it first.
  WITH revoked AS (
    UPDATE public.team_invitations
      SET revoked_at=now(),revoked_by=actor
      WHERE hr_employee_draft_id=d.id AND revoked_at IS NULL AND use_count=0
      RETURNING id
  ) SELECT COALESCE(array_agg(id),'{}'::uuid[]) INTO revoked_invitation_ids FROM revoked;
  IF EXISTS (
    SELECT 1 FROM public.business_memberships m
    JOIN auth.users u ON u.id=m.user_id
    WHERE m.business_id=d.business_id AND lower(u.email)=lower(d.email)
  ) THEN
    RAISE EXCEPTION 'This email already has a membership in the business. Review the existing employee account instead';
  END IF;

  role_code := d.authority_role_code;
  invitation_id := public.create_team_invitation(
    d.business_id,d.branch_id,role_code,d.job_title,'{}'::text[],
    lower(trim(d.email)),d.phone,_token_hash,invitation_expires_at,1,_label
  );

  UPDATE public.team_invitations
    SET hr_employee_draft_id=d.id
    WHERE id=invitation_id;
  UPDATE public.hr_employee_drafts
    SET onboarding_status='invited', confirmed_by=actor, confirmed_at=now(),
        accepted_user_id=NULL,accepted_at=NULL,activated_at=NULL,
        profile_status='ready_to_link', updated_at=now()
    WHERE id=d.id;

  INSERT INTO public.audit_logs(business_id,actor_id,action,entity_table,entity_id,new_data)
  VALUES (d.business_id,actor,'hr.employee.confirm_invite','hr_employee_drafts',d.id::text,
    jsonb_build_object('invitation_id',invitation_id,'revoked_invitation_ids',revoked_invitation_ids,'joining_date',d.joining_date,'branch_id',d.branch_id,'job_title',d.job_title,'role_code',role_code));
  RETURN invitation_id;
END;
$$;
REVOKE ALL ON FUNCTION public.create_hr_employee_invitation(uuid,text,timestamptz,text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_hr_employee_invitation(uuid,text,timestamptz,text) TO authenticated;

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
      AND au.phone_confirmed_at IS NOT NULL
      AND lower(au.email)=lower(i.invitee_email)
      AND lower(d.email)=lower(i.invitee_email)
      AND public.normalize_member_mobile(au.phone)=i.invitee_mobile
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

CREATE OR REPLACE FUNCTION public.hr_get_my_onboarding_status()
RETURNS TABLE(onboarding_status text, joining_date date)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT d.onboarding_status,d.joining_date
  FROM public.hr_employee_drafts d
  WHERE d.accepted_user_id=auth.uid()
  ORDER BY d.accepted_at DESC NULLS LAST
  LIMIT 1
$$;
REVOKE ALL ON FUNCTION public.hr_get_my_onboarding_status() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.hr_get_my_onboarding_status() TO authenticated;

-- Expose only whether a valid invitation belongs to the HR onboarding workflow.
CREATE OR REPLACE FUNCTION public.preview_hr_employee_invitation(_token_hash text)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.team_invitations i
    WHERE i.token_hash=_token_hash AND i.hr_employee_draft_id IS NOT NULL
      AND i.revoked_at IS NULL AND i.expires_at>now() AND i.use_count<i.max_uses
  )
$$;
REVOKE ALL ON FUNCTION public.preview_hr_employee_invitation(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.preview_hr_employee_invitation(text) TO anon, authenticated;

-- HR invitations have their own acceptance RPC so ordinary team invitations keep their existing behaviour.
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
  mobile text;
  d public.hr_employee_drafts;
BEGIN
  IF actor IS NULL THEN RAISE EXCEPTION 'Authentication required' USING ERRCODE='42501'; END IF;
  SELECT email,email_confirmed_at,phone_confirmed_at,phone,encrypted_password
    INTO au FROM auth.users WHERE id=actor;

  SELECT * INTO i FROM public.team_invitations WHERE token_hash=_token_hash FOR UPDATE;
  IF i.id IS NULL OR i.revoked_at IS NOT NULL OR i.expires_at<=now()
     OR i.use_count>=i.max_uses OR i.invited_by=actor THEN
    RAISE EXCEPTION 'Invitation unavailable for this account' USING ERRCODE='42501';
  END IF;
  IF i.hr_employee_draft_id IS NULL THEN
    RAISE EXCEPTION 'This is not an HR employee invitation' USING ERRCODE='P0002';
  END IF;

  mobile := public.normalize_member_mobile(au.phone);
  IF au.email_confirmed_at IS NULL OR au.phone_confirmed_at IS NULL OR mobile IS NULL
     OR COALESCE(au.encrypted_password,'')='' THEN
    RAISE EXCEPTION 'Verify your email and mobile number and set a password before accepting' USING ERRCODE='42501';
  END IF;
  IF i.invitee_email IS NULL OR lower(au.email) IS DISTINCT FROM i.invitee_email
     OR i.invitee_mobile IS NULL OR mobile IS DISTINCT FROM i.invitee_mobile THEN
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

  BEGIN
    UPDATE public.profiles SET phone=mobile
    WHERE id=actor AND phone IS DISTINCT FROM mobile;
  EXCEPTION WHEN unique_violation THEN
    RAISE EXCEPTION 'This mobile number is already registered' USING ERRCODE='42501';
  END;

  UPDATE public.hr_employee_drafts
    SET onboarding_status='accepted',accepted_user_id=actor,accepted_at=now(),updated_at=now()
  WHERE id=d.id;

  INSERT INTO public.team_invitation_uses
    (invitation_id,business_id,user_id,email_verified_at,phone_verified_at)
  VALUES(i.id,i.business_id,actor,au.email_confirmed_at,au.phone_confirmed_at);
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

-- Keep the existing invitation-revocation RPC unchanged; this trigger synchronises HR state.
CREATE OR REPLACE FUNCTION public.hr_sync_onboarding_invitation_revocation()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF NEW.revoked_at IS NOT NULL AND OLD.revoked_at IS NULL AND NEW.hr_employee_draft_id IS NOT NULL THEN
    UPDATE public.hr_employee_drafts
      SET onboarding_status='revoked',accepted_user_id=NULL,accepted_at=NULL,activated_at=NULL,updated_at=now()
    WHERE id=NEW.hr_employee_draft_id AND onboarding_status IN ('invited','accepted');
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.hr_sync_onboarding_invitation_revocation() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER team_invitation_hr_onboarding_revoked
  AFTER UPDATE OF revoked_at ON public.team_invitations
  FOR EACH ROW EXECUTE FUNCTION public.hr_sync_onboarding_invitation_revocation();

-- A free, database-native schedule activates accepted employees on their joining date.
CREATE EXTENSION IF NOT EXISTS pg_cron;
DO $schedule$
DECLARE existing_job bigint;
BEGIN
  SELECT jobid INTO existing_job FROM cron.job
  WHERE jobname='hr_employee_onboarding_activation';
  IF existing_job IS NOT NULL THEN
    PERFORM cron.unschedule(existing_job);
  END IF;
  PERFORM cron.schedule(
    'hr_employee_onboarding_activation',
    '*/5 * * * *',
    'SELECT public.hr_activate_due_employee_onboarding();'
  );

  SELECT jobid INTO existing_job FROM cron.job
  WHERE jobname='hr_employee_onboarding_history_cleanup';
  IF existing_job IS NOT NULL THEN
    PERFORM cron.unschedule(existing_job);
  END IF;
  -- Supabase retains cron.job_run_details indefinitely; keep only 30 days for these HR jobs.
  PERFORM cron.schedule(
    'hr_employee_onboarding_history_cleanup',
    '0 3 * * *',
    'DELETE FROM cron.job_run_details WHERE jobid IN (SELECT jobid FROM cron.job WHERE jobname IN (''hr_employee_onboarding_activation'',''hr_employee_onboarding_history_cleanup'')) AND end_time < now() - interval ''30 days'''
  );
END;
$schedule$;
