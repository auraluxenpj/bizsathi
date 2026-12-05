import { createServerFn } from '@tanstack/react-start';
import { z } from 'zod';
import { requireSupabaseAuth } from '@/integrations/supabase/auth-middleware';
import type { SupabaseClient } from '@supabase/supabase-js';
import { delegationGrantInput, delegationListInput, delegationRevokeInput, teamInviteAcceptInput, teamInviteInput, teamInviteListInput, teamInvitePreviewInput, teamInviteRevokeInput } from './team-access-schemas';

// The tables/RPCs from migration 0042 are not in the generated Supabase types yet.
// eslint-disable-next-line @typescript-eslint/no-explicit-any
const anyDb = (client: unknown) => client as SupabaseClient<any, 'public', any>;
const hex = (bytes: Uint8Array) => Array.from(bytes, b => b.toString(16).padStart(2, '0')).join('');
// 256-bit random token; only its SHA-256 hash is stored. Same scheme as the existing invitation flow.
const newToken = async () => {
  const token = hex(crypto.getRandomValues(new Uint8Array(32)));
  const hash = hex(new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(token))));
  return { token, hash };
};
const hashOf = async (token: string) => hex(new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(token))));
// 42501 = not authorised / unavailable (kept generic on purpose); P0001 = our own plain-language validation messages.
const friendly = (error: { code?: string; message?: string }, fallback: string) =>
  error.code === 'P0001' && error.message ? error.message : error.code === '42501' ? fallback : fallback;

// Invitation-scoped account provisioning for projects where public Auth signups are disabled.
// The raw invitation token is validated server-side; the browser cannot provision arbitrary accounts.
const invitedEmailOtpInput = z.object({ token: z.string().min(64).max(128), email: z.string().email().max(254), fullName: z.string().min(2).max(120) });
export const startInvitedEmailOtp = createServerFn({ method: 'POST' }).inputValidator(invitedEmailOtpInput).handler(async ({ data }) => {
  const [{ supabaseAdmin }, { createClient }] = await Promise.all([
    import('@/integrations/supabase/client.server'),
    import('@supabase/supabase-js'),
  ]);
  const url = process.env['SUPABASE_URL'];
  const key = process.env['SUPABASE_PUBLISHABLE_KEY'];
  if (!url || !key) throw new Error('Employee invitation sign-in is temporarily unavailable. Contact your administrator.');

  const tokenHash = await hashOf(data.token);
  const admin = anyDb(supabaseAdmin);
  const { data: invitation, error: invitationError } = await admin
    .from('team_invitations')
    .select('id,invitee_email,invitee_mobile,hr_employee_draft_id,created_at,expires_at,revoked_at,use_count,max_uses')
    .eq('token_hash', tokenHash)
    .maybeSingle();
  if (invitationError || !invitation || invitation.revoked_at || new Date(invitation.expires_at).getTime() <= Date.now() || invitation.use_count >= invitation.max_uses) {
    throw new Error('This invitation is invalid or has expired. Ask HR for a new invitation.');
  }
  const email = String(invitation.invitee_email ?? '').trim().toLowerCase();
  if (!email || email !== data.email.trim().toLowerCase()) {
    throw new Error('Use the exact email address registered by HR for this invitation.');
  }

  let fullName = data.fullName.trim();
  let mobile = String(invitation.invitee_mobile ?? '');
  if (invitation.hr_employee_draft_id) {
    const { data: draft, error: draftError } = await admin.from('hr_employee_drafts')
      .select('full_name,email,phone,onboarding_status,confirmed_at,joining_date')
      .eq('id', invitation.hr_employee_draft_id).maybeSingle();
    if (draftError || !draft || draft.onboarding_status !== 'invited' || !draft.confirmed_at || !draft.joining_date || String(draft.email).trim().toLowerCase() !== email) {
      throw new Error('This employee invitation is not confirmed by HR or is no longer available.');
    }
    fullName = String(draft.full_name);
    mobile = String(draft.phone ?? mobile);
  }

  // Provision only an account tied to this valid HR invitation. Supabase rejects OTP
  // requests for unconfirmed users when public signups are disabled, even when the
  // user was created by the service role. Mark this invitation-scoped account as
  // confirmed here; no session or password is issued until the employee proves
  // mailbox ownership by completing the OTP challenge below.
  const { error: createError } = await supabaseAdmin.auth.admin.createUser({
    email,
    email_confirm: true,
    user_metadata: {
      full_name: fullName,
      mobile,
      hr_invitation_id: invitation.id,
      hr_invitation_provisioned: true,
    },
  });

  if (createError) {
    const isExistingEmail = createError.code === 'email_exists'
      || /already registered/i.test(createError.message ?? '');
    if (!isExistingEmail) {
      console.error('[Auth] Invitation account provisioning failed:', createError.code ?? createError.status);
      throw new Error('We could not prepare your employee account. Please contact HR.');
    }

    // A previous failed attempt may have left an unconfirmed, unused account.
    // Reuse it only when it is demonstrably tied to this invitation; never
    // confirm an unrelated account or one that has already signed in.
    const { data: userPage, error: userLookupError } = await supabaseAdmin.auth.admin.listUsers({ page: 1, perPage: 1000 });
    const existingUser = userPage?.users?.find((user) => user.email?.trim().toLowerCase() === email);
    if (userLookupError || !existingUser) {
      console.error('[Auth] Invitation account lookup failed:', userLookupError?.message ?? 'user_not_found');
      throw new Error('We could not prepare your employee account. Please contact HR.');
    }

    const markedForInvitation = existingUser.user_metadata?.hr_invitation_id === invitation.id
      && existingUser.user_metadata?.hr_invitation_provisioned === true;
    const createdForThisInvitation = !existingUser.email_confirmed_at
      && !existingUser.last_sign_in_at
      && new Date(existingUser.created_at).getTime() >= new Date(invitation.created_at).getTime()
      && existingUser.user_metadata?.full_name === fullName
      && String(existingUser.user_metadata?.mobile ?? '') === mobile;

    if (!existingUser.email_confirmed_at && !markedForInvitation && !createdForThisInvitation) {
      throw new Error('This email is already associated with an account. Please contact HR.');
    }

    if (!existingUser.email_confirmed_at) {
      const { error: confirmError } = await supabaseAdmin.auth.admin.updateUserById(existingUser.id, {
        email_confirm: true,
        user_metadata: {
          ...existingUser.user_metadata,
          full_name: fullName,
          mobile,
          hr_invitation_id: invitation.id,
          hr_invitation_provisioned: true,
        },
      });
      if (confirmError) {
        console.error('[Auth] Invitation account confirmation failed:', confirmError.code ?? confirmError.status);
        throw new Error('We could not prepare your employee account. Please contact HR.');
      }
    }
  }

  const anon = createClient(url, key, { auth: { persistSession: false, autoRefreshToken: false } });
  const { error: otpError } = await anon.auth.signInWithOtp({
    email,
    options: { shouldCreateUser: false },
  });
  if (otpError) {
    console.error('[Auth] Invitation email OTP request failed:', otpError.code ?? otpError.status);
    throw new Error('Your account is prepared, but the email code could not be sent. Please wait a minute and try again.');
  }
  return { ok: true };
});

export const createTeamInvitation = createServerFn({ method: 'POST' }).middleware([requireSupabaseAuth]).inputValidator(teamInviteInput).handler(async ({ data, context }) => {
  const { token, hash } = await newToken();
  const expiresAt = new Date(Date.now() + data.expiresInHours * 3_600_000).toISOString();
  const { data: invitationId, error } = await anyDb(context.supabase).rpc('create_team_invitation', {
    _business_id: data.businessId, _branch_id: data.branchId, _role: data.role, _job_title: data.jobTitle ?? null,
    _denied: data.deniedPermissions, _invitee_email: data.inviteeEmail, _invitee_mobile: data.inviteeMobile, _token_hash: hash, _expires_at: expiresAt, _max_uses: data.maxUses, _label: data.label ?? null,
  });
  if (error) throw new Error(friendly(error, 'You are not allowed to invite this role into this branch.'));
  // The raw token is returned exactly once. The page builds `${origin}/join#token=...` (fragment: not sent to servers or logs).
  return { invitationId: invitationId as string, token, path: `/join#token=${token}`, expiresAt };
});

export const listTeamInvitations = createServerFn({ method: 'GET' }).middleware([requireSupabaseAuth]).inputValidator(teamInviteListInput).handler(async ({ data, context }) => {
  // Row Level Security decides what the caller can see: admins and the master owner see the business, managers see their own.
  let q = anyDb(context.supabase).from('team_invitations_status').select('id,branch_id,role_code,job_title,label,invited_by,expires_at,max_uses,use_count,revoked_at,created_at,invitee_mobile_masked,invitee_email_masked,status').eq('business_id', data.businessId).order('created_at', { ascending: false }).limit(200);
  if (data.branchId) q = q.eq('branch_id', data.branchId);
  const { data: invitations, error } = await q;
  if (error) throw new Error('Invitations could not be loaded.');
  const ids = (invitations ?? []).map((i: { id: string }) => i.id);
  const { data: uses } = ids.length
    ? await anyDb(context.supabase).from('team_invitation_uses').select('invitation_id,user_id,accepted_at,profiles:user_id(full_name)').in('invitation_id', ids)
    : { data: [] };
  return { invitations: invitations ?? [], members: uses ?? [] };
});

export const revokeTeamInvitation = createServerFn({ method: 'POST' }).middleware([requireSupabaseAuth]).inputValidator(teamInviteRevokeInput).handler(async ({ data, context }) => {
  const { error } = await anyDb(context.supabase).rpc('revoke_team_invitation', { _invitation_id: data.invitationId });
  if (error) throw new Error('Invitation could not be revoked.');
  return { ok: true };
});

// Public preview for the signup page. No login needed, no ids or hashes returned, identical empty answer for every invalid token.
export const previewTeamInvitation = createServerFn({ method: 'POST' }).inputValidator(teamInvitePreviewInput).handler(async ({ data }) => {
  const { createClient } = await import('@supabase/supabase-js');
  const url = process.env['SUPABASE_URL']; const key = process.env['SUPABASE_PUBLISHABLE_KEY'];
  if (!url || !key) return { invitation: null };
  const anon = createClient(url, key, { auth: { persistSession: false, autoRefreshToken: false } });
  const tokenHash = await hashOf(data.token);
  const { data: rows, error } = await anyDb(anon).rpc('preview_team_invitation', { _token_hash: tokenHash });
  const row = Array.isArray(rows) ? rows[0] : null;
  if (error || !row) return { invitation: null };
  const { data: hrOnboarding, error: hrPreviewError } = await anyDb(anon).rpc('preview_hr_employee_invitation', { _token_hash: tokenHash });
  if (hrPreviewError) return { invitation: null };
  return { invitation: { businessName: row.business_name as string, branchName: row.branch_name as string, roleName: row.role_name as string, jobTitle: (row.job_title ?? null) as string | null, inviterName: row.inviter_name as string, expiresAt: row.expires_at as string, seatsLeft: row.seats_left as number, inviteeMobileMasked: (row.invitee_mobile_masked ?? null) as string | null, inviteeEmailMasked: (row.invitee_email_masked ?? null) as string | null, hrOnboarding: hrOnboarding === true } };
});

// HR invitations require verified email + employee password; ordinary invitations retain their existing email-and-mobile checks.
export const acceptTeamInvitation = createServerFn({ method: 'POST' }).middleware([requireSupabaseAuth]).inputValidator(teamInviteAcceptInput).handler(async ({ data, context }) => {
  const client = anyDb(context.supabase);
  const tokenHash = await hashOf(data.token);
  const hrResult = await client.rpc('accept_hr_employee_invitation', { _token_hash: tokenHash });
  let businessId: string | null = null;
  let isHrOnboarding = false;
  if (hrResult.error?.code === 'P0002') {
    const standardResult = await client.rpc('accept_team_invitation', { _token_hash: tokenHash });
    if (standardResult.error) throw new Error('This invitation is unavailable, expired, full, or your email and mobile number are not both verified.');
    businessId = standardResult.data as string;
  } else if (hrResult.error) {
    throw new Error('This HR invitation is unavailable. Verify your email, set a password, and contact Auraluxe HR if the problem continues.');
  } else {
    businessId = hrResult.data as string;
    isHrOnboarding = true;
  }
  if (!isHrOnboarding) return { businessId, onboarding: null, statusCheckFailed: false };
  const { data: rows, error: statusError } = await client.rpc('hr_get_my_onboarding_status');
  return {
    businessId,
    onboarding: statusError ? null : (Array.isArray(rows) ? rows[0] ?? null : null),
    statusCheckFailed: Boolean(statusError),
  };
});

export const grantBranchDelegation = createServerFn({ method: 'POST' }).middleware([requireSupabaseAuth]).inputValidator(delegationGrantInput).handler(async ({ data, context }) => {
  const { data: grantId, error } = await anyDb(context.supabase).rpc('grant_branch_delegation', {
    _business_id: data.businessId, _branch_id: data.branchId, _manager: data.managerUserId, _roles: data.roles, _max_uses: data.maxUses, _max_days: data.maxDays,
  });
  if (error) throw new Error(friendly(error, 'You are not allowed to delegate this authority.'));
  return { grantId: grantId as string };
});

export const revokeBranchDelegation = createServerFn({ method: 'POST' }).middleware([requireSupabaseAuth]).inputValidator(delegationRevokeInput).handler(async ({ data, context }) => {
  const { error } = await anyDb(context.supabase).rpc('revoke_branch_delegation', { _grant_id: data.grantId });
  if (error) throw new Error('Delegation could not be revoked.');
  return { ok: true };
});

export const listBranchDelegations = createServerFn({ method: 'GET' }).middleware([requireSupabaseAuth]).inputValidator(delegationListInput).handler(async ({ data, context }) => {
  const { data: grants, error } = await anyDb(context.supabase).from('delegation_grants').select('id,branch_id,manager_user_id,allowed_role_codes,can_invite,max_invite_uses,max_invite_days,created_at,revoked_at').eq('business_id', data.businessId).is('revoked_at', null).order('created_at', { ascending: false });
  if (error) throw new Error('Delegations could not be loaded.');
  return { grants: grants ?? [] };
});

// Access-related audit trail for admins and the master owner (row level security hides it from everyone else).
export const listAccessAudit = createServerFn({ method: 'GET' }).middleware([requireSupabaseAuth]).inputValidator(delegationListInput).handler(async ({ data, context }) => {
  const db = anyDb(context.supabase);
  const { data: branchManager } = await db.rpc('has_business_access_role', { _business: data.businessId, _role_code: 'position_branch_manager' });
  const { data: legacyBranchManager } = await db.rpc('has_business_access_role', { _business: data.businessId, _role_code: 'legacy_branch_manager' });
  let auditQuery = db.from('audit_logs').select('id,actor_id,action,entity_id,created_at').eq('business_id', data.businessId)
    .or('action.like.team_invite.%,action.like.delegation.%,action.like.job_title.%,action.like.access_role.branch_%');
  if (branchManager || legacyBranchManager) auditQuery = auditQuery.eq('actor_id', context.userId);
  const { data: rows, error } = await auditQuery.order('created_at', { ascending: false }).limit(100);
  if (error) throw new Error('Activity log could not be loaded.');
  const actorIds = [...new Set((rows ?? []).map((r: { actor_id: string | null }) => r.actor_id).filter(Boolean))] as string[];
  const { data: people } = actorIds.length ? await db.from('profiles').select('id,full_name').in('id', actorIds) : { data: [] };
  const names = Object.fromEntries((people ?? []).map((p: { id: string; full_name: string | null }) => [p.id, p.full_name ?? 'Unknown']));
  return { entries: (rows ?? []).map((r: { id: number; actor_id: string | null; action: string; entity_id: string | null; created_at: string }) => ({ id: r.id, action: r.action, entityId: r.entity_id, created_at: r.created_at, actor: r.actor_id ? names[r.actor_id] ?? 'Unknown' : 'System' })) };
});
