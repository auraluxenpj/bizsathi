-- 0198: accept all Nepal cellular mobile system-code series (96, 97 and 98).
-- 96-series numbers were missing from the legacy invitation constraint.
-- Existing invitation numbers are not modified.
ALTER TABLE public.team_invitations
  DROP CONSTRAINT IF EXISTS team_invitations_invitee_mobile_check;

ALTER TABLE public.team_invitations
  ADD CONSTRAINT team_invitations_invitee_mobile_check
  CHECK (invitee_mobile IS NULL OR invitee_mobile ~ '^9[678][0-9]{8}$');
