import { useEffect, useState } from 'react';
type RoleCode = 'accountant' | 'admin' | 'branch_manager' | 'staff' | 'viewer';
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { useServerFn } from '@tanstack/react-start';
import { ShieldCheck, Users, UserPlus, Ban, ClipboardList, ChevronDown } from 'lucide-react';
import { Button } from '@/components/ui/button';
import { Dialog, DialogContent, DialogFooter, DialogHeader, DialogTitle } from '@/components/ui/dialog';
import { RolePermissions } from '@/components/role-permissions';
import { jobTitleCodes, jobTitles, type JobTitle } from '@/lib/job-titles';
import { setBranchAccess, updateMember } from '@/lib/business.functions';
import { normalizeVerifiedNepalMobile } from '@/lib/login-identifier';
import {
  createTeamInvitation,
  grantBranchDelegation,
  listAccessAudit,
  listBranchDelegations,
  listTeamInvitations,
  revokeBranchDelegation,
  revokeTeamInvitation,
} from '@/lib/team-access.functions';

type Branch = { id: string; name: string; code: string; is_active: boolean };
type Member = { user_id: string; role_code: string; job_title: string | null; status: string; profiles?: { full_name: string | null } | null };
type BranchAccess = { user_id: string; branch_id: string };
type MemberRole = { userId: string; roleId: string; roleCode: string; roleName: string; authorityRank: number; isDefault: boolean; assignedAt: string };
type LegacyInvitation = { id: string; email: string | null; mobile: string | null; invitee_name: string | null; job_title: string | null; role_code: string; expires_at: string; accepted_at: string | null; revoked_at: string | null; created_at: string };


const titleLabel: Record<JobTitle, string> = {
  partner: 'Partner / Administrator',
  manager: 'Manager',
  branch_manager: 'Branch Manager',
  accountant: 'Accountant',
  department_manager: 'Department Manager',
  sales_person: 'Cashier / POS',
  stock_manager: 'Inventory Manager',
  entry_person: 'Store Assistant',
  viewer: 'Read-only Viewer',
};
const roleForTitle: Record<JobTitle, RoleCode> = {
  partner: 'admin', manager: 'accountant', branch_manager: 'branch_manager', accountant: 'accountant',
  department_manager: 'staff', sales_person: 'staff', stock_manager: 'staff', entry_person: 'staff', viewer: 'viewer',
};
const roleRank: Record<string, number> = { owner: 100, admin: 80, accountant: 60, branch_manager: 50, staff: 40, viewer: 20 };

export function TeamAccessPanel({
  businessId, branches, members, branchAccess, memberRoles = [], userId, isAdmin, isOwner, isBranchManager = false,
  legacyInvitations = [], legacyTitles = [], onLegacyReissue, onLegacyChangeRole, onLegacyRevoke,
  legacyActionsPending = false, legacyInviteLink = '', viewMode = 'all',
}: {
  businessId: string;
  branches: Branch[];
  members: Member[];
  branchAccess: BranchAccess[];
  memberRoles?: MemberRole[];
  userId: string;
  isAdmin: boolean;
  isOwner: boolean;
  isBranchManager?: boolean;
  legacyInvitations?: LegacyInvitation[];
  legacyTitles?: JobTitle[];
  onLegacyReissue?: (invitationId: string, mobile: string) => void;
  onLegacyChangeRole?: (invitationId: string, jobTitle: JobTitle) => void;
  onLegacyRevoke?: (invitationId: string) => void;
  legacyActionsPending?: boolean;
  legacyInviteLink?: string;
  viewMode?: 'employees' | 'positions' | 'all';
}) {
  const client = useQueryClient();
  const listInvitesFn = useServerFn(listTeamInvitations);
  const listDelegationsFn = useServerFn(listBranchDelegations);
  const listAuditFn = useServerFn(listAccessAudit);
  const createInviteFn = useServerFn(createTeamInvitation);
  const grantFn = useServerFn(grantBranchDelegation);
  const revokeGrantFn = useServerFn(revokeBranchDelegation);
  const revokeInviteFn = useServerFn(revokeTeamInvitation);
  const setBranchAccessFn = useServerFn(setBranchAccess);
  const updateMemberFn = useServerFn(updateMember);

  const invitations = useQuery({
    queryKey: ['team-invitations', businessId],
    queryFn: () => listInvitesFn({ data: { businessId } }),
    enabled: Boolean(businessId),
  });
  const delegations = useQuery({
    queryKey: ['team-delegations', businessId],
    queryFn: () => listDelegationsFn({ data: { businessId } }),
    enabled: Boolean(businessId),
  });
  const audit = useQuery({
    queryKey: ['team-access-audit', businessId],
    queryFn: () => listAuditFn({ data: { businessId } }),
    enabled: Boolean(businessId),
  });

  const [branchId, setBranchId] = useState('');
  const selectedBranchId = branches.some((b) => b.id === branchId) ? branchId : branches[0]?.id ?? '';
  const [managerUserId, setManagerUserId] = useState('');
  const [delegatedRoles, setDelegatedRoles] = useState<string[]>(['staff', 'viewer']);
  const [inviteeEmail, setInviteeEmail] = useState('');
  const [inviteeMobile, setInviteeMobile] = useState('');
  const [expiryDays, setExpiryDays] = useState(7);
  const [jobTitle, setJobTitle] = useState<JobTitle | ''>('sales_person');
  const [label, setLabel] = useState('');
  const [inviteLink, setInviteLink] = useState('');
  const [message, setMessage] = useState('');
  const [addStaffOpen, setAddStaffOpen] = useState(false);
  const [permissionOpen, setPermissionOpen] = useState(false);

  const currentGrant = delegations.data?.grants.find((g: { branch_id: string; manager_user_id: string }) =>
    g.branch_id === selectedBranchId && g.manager_user_id === userId);
  const currentGrantRoles = (currentGrant?.allowed_role_codes ?? []) as string[];
  const allowedInviteRoles: RoleCode[] = isBranchManager
    ? currentGrantRoles.filter((r) => r === 'staff' || r === 'viewer') as RoleCode[]
    : isAdmin
      ? (isOwner ? ['admin', 'branch_manager', 'accountant', 'staff', 'viewer'] : ['branch_manager', 'accountant', 'staff', 'viewer'])
      : currentGrantRoles.filter((r) => (roleRank[r] ?? 100) < 60) as RoleCode[];
  const maxAllowedDays = currentGrant?.max_invite_days ?? 30;
  const effectiveExpiryDays = Math.min(expiryDays, maxAllowedDays);
  const inviteMobileValid = Boolean(normalizeVerifiedNepalMobile(inviteeMobile));
  const availableTitles: JobTitle[] = jobTitleCodes.filter((title) =>
    allowedInviteRoles.includes(roleForTitle[title]) && (isOwner || title !== 'partner')
  );
  const inviteRole: RoleCode = jobTitle ? roleForTitle[jobTitle] : 'staff';
  const availableTitlesKey = availableTitles.join('|');
  useEffect(() => {
    if (!availableTitles.length) setJobTitle('');
    else if (!jobTitle || !availableTitles.includes(jobTitle)) setJobTitle(availableTitles[0] ?? '');
  }, [availableTitlesKey, jobTitle]);
  const eligibleManagers = members.filter((m) =>
    m.status === 'active' && memberRoles.some((r) => r.userId === m.user_id && ['position_branch_manager','legacy_branch_manager'].includes(r.roleCode)) &&
    branchAccess.some((g) => g.user_id === m.user_id && g.branch_id === selectedBranchId));
  const selectedManager = eligibleManagers.find((m) => m.user_id === managerUserId);

  const refresh = () => {
    void client.invalidateQueries({ queryKey: ['team-invitations', businessId] });
    void client.invalidateQueries({ queryKey: ['team-delegations', businessId] });
    void client.invalidateQueries({ queryKey: ['team-access-audit', businessId] });
  };

  const createInvite = useMutation({
    mutationFn: () => createInviteFn({ data: {
      businessId, branchId: selectedBranchId, role: inviteRole, inviteeEmail, inviteeMobile,
      jobTitle: jobTitle && availableTitles.includes(jobTitle) ? jobTitle : undefined,
      deniedPermissions: [],
      expiresInHours: effectiveExpiryDays * 24, maxUses: 1, label: label || undefined,
    } }),
    onSuccess: (result) => {
      setInviteLink(`${window.location.origin}${result.path}`);
      setMessage('Invitation link created. Share it with the invited team member.');
      setLabel('');
      setInviteeEmail('');
      setInviteeMobile('');
      refresh();
    },
    onError: (error) => setMessage(error instanceof Error ? error.message : 'Invitation could not be created.'),
  });

  const grant = useMutation({
    mutationFn: () => grantFn({ data: {
      businessId, branchId: selectedBranchId, managerUserId,
      roles: delegatedRoles as ('staff' | 'viewer')[],
      maxUses: 25, maxDays: 14,
    } }),
    onSuccess: () => { setMessage('Branch delegation updated.'); refresh(); },
    onError: (error) => setMessage(error instanceof Error ? error.message : 'Delegation could not be saved.'),
  });
  const revokeGrant = useMutation({
    mutationFn: (grantId: string) => revokeGrantFn({ data: { grantId } }),
    onSuccess: () => { setMessage('Delegation revoked.'); refresh(); },
    onError: () => setMessage('Delegation could not be revoked.'),
  });
  const branchAccessMutation = useMutation({
    mutationFn: (v: { userId: string; branchId: string; allowed: boolean }) => setBranchAccessFn({ data: { businessId, userId: v.userId, branchId: v.branchId, allowed: v.allowed } }),
    onSuccess: () => { setMessage('Employee branch access updated.'); void client.invalidateQueries({ queryKey: ['business-access', businessId] }); },
    onError: (error) => setMessage(error instanceof Error ? error.message : 'Branch access could not be changed.'),
  });
  const positionMutation = useMutation({
    mutationFn: (v: { userId: string; jobTitle: JobTitle; status: string }) => updateMemberFn({ data: {
      businessId, userId: v.userId, role: (members.find((m) => m.user_id === v.userId)?.role_code as RoleCode | undefined) ?? 'staff', status: v.status === 'suspended' ? 'suspended' : 'active', jobTitle: v.jobTitle,
    } }),
    onSuccess: () => { setMessage('Employee role updated.'); void client.invalidateQueries({ queryKey: ['business-access', businessId] }); void client.invalidateQueries({ queryKey: ['permissions', businessId] }); },
    onError: (error) => setMessage(error instanceof Error ? error.message : 'Employee role could not be changed.'),
  });
  const revokeInvite = useMutation({
    mutationFn: (invitationId: string) => revokeInviteFn({ data: { invitationId } }),
    onSuccess: () => { setMessage('Invitation revoked.'); setInviteLink(''); refresh(); },
    onError: () => setMessage('Invitation could not be revoked.'),
  });

  return (
    <section className="team-access-workspace space-y-4 border-b py-5" aria-labelledby="team-access-heading">
      {viewMode !== 'positions' && <>
      <section className="team-access-employee-card team-access-card rounded-xl border p-4 md:p-5">
        <div className="mb-4 flex flex-wrap items-center justify-between gap-3">
          <h3 className="font-semibold">Employees ({members.length})</h3>
          {availableTitles.length > 0 && selectedBranchId && <Button size="sm" onClick={() => setAddStaffOpen(true)}><UserPlus className="mr-2 size-4" />Add Staff</Button>}
        </div>
        {members.length ? <>
          <div data-testid="team-access-employees-mobile" className="grid gap-3 md:hidden">{members.map((m) => {
            const assignedAuthority = memberRoles.filter((r) => r.userId === m.user_id).reduce((rank, r) => Math.max(rank, r.authorityRank), 0);
            const effectiveAuthority = Math.max(roleRank[m.role_code] ?? 0, assignedAuthority);
            const protectedMember = m.user_id === userId || effectiveAuthority >= (isOwner ? 100 : 80);
            const employeeName = m.profiles?.full_name || m.user_id.slice(0, 8);
            const permittedPositions: JobTitle[] = isBranchManager ? ['department_manager','sales_person','stock_manager','entry_person','viewer'] : jobTitleCodes.filter((title) => isOwner || title !== 'partner');
            return <article key={m.user_id} className="rounded-lg border p-3">
              <div className="flex min-w-0 items-start justify-between gap-3"><div className="min-w-0"><p className="break-words font-medium">{employeeName}</p><p className="mt-1 text-sm text-muted-foreground">{jobTitles[(m.job_title ?? '') as JobTitle]?.label ?? ({staff:'Staff',viewer:'Viewer',accountant:'Accountant',branch_manager:'Branch Manager',admin:'Administrator',owner:'Owner'} as Record<string,string>)[m.role_code] ?? m.role_code}</p></div><span className="shrink-0 rounded-md bg-emerald-50 px-2 py-1 text-xs font-medium text-emerald-700">{m.status === 'active' ? 'Active' : m.status}</span></div>
              {isAdmin && !protectedMember ? <label className="mt-3 block text-sm">Change role<select aria-label={`Change role for ${employeeName}`} className="mt-1 h-11 w-full rounded-md border bg-background px-3" value={m.job_title ?? ''} disabled={positionMutation.isPending} onChange={(e) => positionMutation.mutate({ userId: m.user_id, jobTitle: e.target.value as JobTitle, status: m.status })}><option value="" disabled>Select role</option>{permittedPositions.map((title) => <option key={title} value={title}>{jobTitles[title].label}</option>)}</select></label> : <p className="mt-3 text-xs text-muted-foreground">Role changes restricted</p>}
            </article>;
          })}</div>
          <div className="hidden overflow-x-auto md:block"><table className="team-access-table w-full min-w-[620px] text-left text-sm"><thead><tr className="border-b bg-muted/30 text-xs text-muted-foreground"><th className="px-3 py-3 font-medium">Staff Name</th><th className="px-3 py-3 font-medium">Role</th><th className="px-3 py-3 font-medium">Status</th><th className="px-3 py-3 font-medium">Action</th></tr></thead><tbody className="divide-y">{members.map((m) => {
            const assignedAuthority = memberRoles.filter((r) => r.userId === m.user_id).reduce((rank, r) => Math.max(rank, r.authorityRank), 0);
            const effectiveAuthority = Math.max(roleRank[m.role_code] ?? 0, assignedAuthority);
            const protectedMember = m.user_id === userId || effectiveAuthority >= (isOwner ? 100 : 80);
            const employeeName = m.profiles?.full_name || m.user_id.slice(0, 8);
            const permittedPositions: JobTitle[] = isBranchManager ? ['department_manager','sales_person','stock_manager','entry_person','viewer'] : jobTitleCodes.filter((title) => isOwner || title !== 'partner');
            return <tr key={m.user_id}><td className="px-3 py-3 font-medium">{employeeName}</td><td className="px-3 py-3">{jobTitles[(m.job_title ?? '') as JobTitle]?.label ?? ({staff:'Staff',viewer:'Viewer',accountant:'Accountant',branch_manager:'Branch Manager',admin:'Administrator',owner:'Owner'} as Record<string,string>)[m.role_code] ?? m.role_code}</td><td className="px-3 py-3"><span className="inline-flex rounded-md bg-emerald-50 px-2 py-1 text-xs font-medium text-emerald-700">{m.status === 'active' ? 'Active' : m.status}</span></td><td className="px-3 py-3">{isAdmin && !protectedMember ? <select aria-label={`Change role for ${employeeName}`} className="h-9 max-w-48 rounded-md border bg-background px-2" value={m.job_title ?? ''} disabled={positionMutation.isPending} onChange={(e) => positionMutation.mutate({ userId: m.user_id, jobTitle: e.target.value as JobTitle, status: m.status })}><option value="" disabled>Select role</option>{permittedPositions.map((title) => <option key={title} value={title}>{jobTitles[title].label}</option>)}</select> : <span className="text-xs text-muted-foreground">—</span>}</td></tr>;
          })}</tbody></table></div>
        </> : <p className="text-sm text-muted-foreground">No staff added yet.</p>}
      </section>

      <details className="team-access-details rounded-lg border px-4 py-3">
        <summary className="cursor-pointer text-sm font-medium">Branch access</summary>
        <div className="mt-3">{members.length ? <>
          <div data-testid="team-access-branch-mobile" className="grid gap-3 md:hidden">{members.map((m) => {
            const assignedAuthority = memberRoles.filter((r) => r.userId === m.user_id).reduce((rank, r) => Math.max(rank, r.authorityRank), 0);
            const effectiveAuthority = Math.max(roleRank[m.role_code] ?? 0, assignedAuthority);
            const protectedMember = m.user_id === userId || effectiveAuthority >= (isOwner ? 100 : 80);
            const employeeName = m.profiles?.full_name || m.user_id.slice(0, 8);
            return <article key={m.user_id} className="rounded-lg border p-3"><p className="font-medium">{employeeName}</p><div className="mt-2 grid gap-2 sm:grid-cols-2">{branches.map((b) => <label key={b.id} className="flex min-h-11 items-center justify-between gap-3 rounded-md border px-3 py-2 text-sm"><span className="min-w-0 break-words">{b.name}</span><input className="size-4 shrink-0" aria-label={`Grant ${b.name} access`} type="checkbox" checked={branchAccess.some((x) => x.user_id === m.user_id && x.branch_id === b.id)} disabled={!isAdmin || isBranchManager || protectedMember || branchAccessMutation.isPending} onChange={(e) => branchAccessMutation.mutate({ userId: m.user_id, branchId: b.id, allowed: e.target.checked })} /></label>)}</div></article>;
          })}</div>
          <div className="hidden overflow-x-auto md:block"><table className="team-access-table w-full min-w-[520px] text-left text-sm"><thead><tr className="border-b text-xs text-muted-foreground"><th className="px-3 py-2">Staff Name</th>{branches.map((b) => <th key={b.id} className="px-3 py-2 text-center">{b.name}</th>)}</tr></thead><tbody className="divide-y">{members.map((m) => {
            const assignedAuthority = memberRoles.filter((r) => r.userId === m.user_id).reduce((rank, r) => Math.max(rank, r.authorityRank), 0);
            const effectiveAuthority = Math.max(roleRank[m.role_code] ?? 0, assignedAuthority);
            const protectedMember = m.user_id === userId || effectiveAuthority >= (isOwner ? 100 : 80);
            return <tr key={m.user_id}><td className="px-3 py-2">{m.profiles?.full_name || m.user_id.slice(0, 8)}</td>{branches.map((b) => <td key={b.id} className="px-3 py-2 text-center"><input aria-label={`Grant ${b.name} access`} type="checkbox" checked={branchAccess.some((x) => x.user_id === m.user_id && x.branch_id === b.id)} disabled={!isAdmin || isBranchManager || protectedMember || branchAccessMutation.isPending} onChange={(e) => branchAccessMutation.mutate({ userId: m.user_id, branchId: b.id, allowed: e.target.checked })} /></td>)}</tr>;
          })}</tbody></table></div>
        </> : <p className="text-sm text-muted-foreground">No employees available for branch assignment.</p>}</div>
      </details>

      <details className="rounded-lg border px-4 py-3">
        <summary className="cursor-pointer text-sm font-medium">Branch delegation</summary>
        <div className="mt-3">
          <p className="mb-4 text-sm text-muted-foreground">{isBranchManager ? 'Manage employees in your assigned branch.' : 'Assign a Branch Manager and set the roles they may invite.'}</p>
          <label className="mb-3 block text-sm">Branch<select className="mt-1 h-10 w-full rounded-md border bg-background px-3" value={selectedBranchId} onChange={(e) => { setBranchId(e.target.value); setManagerUserId(''); }} disabled={!branches.length}>{branches.map((b) => <option key={b.id} value={b.id}>{b.name} ({b.code})</option>)}</select></label>
          {isAdmin && !isBranchManager ? <>
            <label className="mb-3 block text-sm">Branch Manager<select className="mt-1 h-10 w-full rounded-md border bg-background px-3" value={managerUserId} onChange={(e) => setManagerUserId(e.target.value)}><option value="">Select a Branch Manager</option>{eligibleManagers.map((m) => <option key={m.user_id} value={m.user_id}>{m.profiles?.full_name || m.user_id.slice(0, 8)}</option>)}</select></label>
            <div className="mb-4 space-y-2 text-sm">{(['staff','viewer'] as const).map((r) => <label key={r} className="flex items-center gap-2"><input type="checkbox" checked={delegatedRoles.includes(r)} onChange={(e) => setDelegatedRoles((old) => e.target.checked ? [...old,r] : old.filter((x) => x !== r))} />{r === 'staff' ? 'Staff roles' : 'Read-only access'}</label>)}</div>
            <Button disabled={!selectedManager || !delegatedRoles.length || grant.isPending} onClick={() => grant.mutate()}>{grant.isPending ? 'Saving…' : 'Save delegation'}</Button>
          </> : currentGrant ? <p className="text-sm">Delegation active for this branch.</p> : <p className="text-sm text-muted-foreground">No delegation assigned.</p>}
          {isAdmin && !isBranchManager && (delegations.data?.grants ?? []).filter((g: { branch_id: string }) => g.branch_id === selectedBranchId).map((g: { id: string; manager_user_id: string; allowed_role_codes: string[] }) => <div key={g.id} className="mt-3 flex items-center justify-between gap-3 border-t pt-3 text-sm"><span>{members.find((m) => m.user_id === g.manager_user_id)?.profiles?.full_name || 'Branch Manager'}</span><Button size="sm" variant="outline" disabled={revokeGrant.isPending} onClick={() => revokeGrant.mutate(g.id)}>Revoke</Button></div>)}
        </div>
      </details>

      <div className="flex justify-end">
        <Dialog open={addStaffOpen} onOpenChange={setAddStaffOpen}>

          <DialogContent className="max-h-[90vh] max-w-xl overflow-y-auto rounded-lg p-0">
            <DialogHeader className="border-b px-6 py-5"><DialogTitle className="text-xl">Add New Staff</DialogTitle></DialogHeader>
            <div className="space-y-5 px-6 py-5">
              {branches.length > 1 && <label className="block text-sm font-medium">Branch<select className="mt-2 h-11 w-full rounded-md border bg-background px-3 font-normal" value={selectedBranchId} onChange={(e) => setBranchId(e.target.value)}>{branches.map((b) => <option key={b.id} value={b.id}>{b.name}</option>)}</select></label>}
              <div><p className="mb-2 text-sm font-medium">Select Role</p>
                <div className="grid grid-cols-1 gap-2 sm:grid-cols-2">
                  {availableTitles.map((t) => <button key={t} type="button" onClick={() => setJobTitle(t)} aria-pressed={jobTitle === t} className={`flex min-h-12 items-center justify-between rounded-md border px-4 py-3 text-left text-sm transition-colors ${jobTitle === t ? 'border-[#36C39C] bg-[#E4FBEE] text-[#15966f]' : 'border-[#E7E2E9] bg-white hover:bg-muted/40'}`}><span>{titleLabel[t]}</span><span className={`flex size-4 items-center justify-center rounded-full border ${jobTitle === t ? 'border-[#36C39C] bg-[#36C39C] text-white' : 'border-muted-foreground/40'}`}>{jobTitle === t ? '✓' : ''}</span></button>)}
                </div>
              </div>
              <div className="space-y-3">
                <label className="block text-sm font-medium">Email<input className="mt-2 h-11 w-full rounded-md border bg-background px-3 font-normal" type="email" autoComplete="email" maxLength={254} placeholder="staff@example.com" value={inviteeEmail} onChange={(e) => setInviteeEmail(e.target.value)} /></label>
                <label className="block text-sm font-medium">Mobile number<input className="mt-2 h-11 w-full rounded-md border bg-background px-3 font-normal" type="tel" inputMode="tel" autoComplete="tel" maxLength={20} placeholder="96 / 97 / 98 series" value={inviteeMobile} onChange={(e) => setInviteeMobile(e.target.value)} /></label>
              </div>
              <div className="team-access-permission-callout rounded-md border px-4 py-3 text-sm">
                <p>You can view or modify the staff permission access.</p>
                <button type="button" className="mt-1 font-medium text-primary underline underline-offset-2" onClick={() => setPermissionOpen(true)}>Manage Permissions</button>
              </div>
              {inviteLink && <div className="rounded-md border p-3"><p className="mb-2 text-sm font-medium">Invitation link</p><input aria-label="Team invitation link" readOnly className="h-10 w-full rounded-md border bg-background px-2 text-xs" value={inviteLink} /><div className="mt-2 flex gap-2"><Button size="sm" variant="outline" onClick={() => { void navigator.clipboard.writeText(inviteLink); setMessage('Invitation link copied.'); }}>Copy link</Button><Button size="sm" variant="outline" onClick={() => { window.open(`https://wa.me/?text=${encodeURIComponent(`Join our team on Sutra: ${inviteLink}`)}`, '_blank', 'noopener,noreferrer'); }}>Share on WhatsApp</Button></div></div>}
            </div>
            <DialogFooter className="border-t px-6 py-4">
              <Button variant="outline" onClick={() => setAddStaffOpen(false)}>Cancel</Button>
              <Button className="bg-[#00B382] hover:bg-[#009f74]" disabled={!selectedBranchId || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(inviteeEmail.trim()) || !inviteMobileValid || !jobTitle || !availableTitles.includes(jobTitle) || !allowedInviteRoles.includes(inviteRole) || createInvite.isPending} onClick={() => createInvite.mutate()}>{createInvite.isPending ? 'Adding…' : 'Add Staff'}</Button>
            </DialogFooter>
          </DialogContent>
        </Dialog>
        <Dialog open={permissionOpen} onOpenChange={setPermissionOpen}>
          <DialogContent className="max-h-[88vh] max-w-6xl overflow-y-auto rounded-lg p-0">
            <DialogHeader className="border-b px-6 py-4"><DialogTitle>{jobTitle ? titleLabel[jobTitle] : 'Staff'} Permissions</DialogTitle></DialogHeader>
            <div className="px-6 py-2"><RolePermissions businessId={businessId} isOwner={isOwner} /></div>
            <DialogFooter className="border-t px-6 py-4"><Button onClick={() => setPermissionOpen(false)} className="bg-[#00B382] hover:bg-[#009f74]">Done</Button></DialogFooter>
          </DialogContent>
        </Dialog>
      </div>

      {message && <p role="status" className="border-l-2 border-primary pl-3 text-sm">{message}</p>}

      <details name="team-access-sections" className="team-access-details rounded-xl border p-4 md:p-5">
        <summary className="flex cursor-pointer list-none items-center justify-between gap-3 font-semibold [&::-webkit-details-marker]:hidden"><span className="flex items-center gap-2"><Users className="size-4 text-primary" />Invitation history & activity</span><span className="text-xs font-normal text-muted-foreground">{(invitations.data?.invitations.length ?? 0) + legacyInvitations.length} invitations</span></summary>
        <div className="mt-4 grid gap-5 xl:grid-cols-[1.2fr_1fr]">
        <div className="rounded-xl border p-4 md:p-5">
          <div className="mb-3 flex items-center gap-2"><Users className="size-4 text-primary" /><h4 className="font-semibold">Invitations</h4></div>
          {invitations.isPending ? <p className="text-sm text-muted-foreground">Loading branch-locked invitations…</p> : invitations.error ? <p role="alert" className="text-sm text-destructive">Branch-locked invitations could not be loaded.</p> : !(invitations.data?.invitations.length) ? <p className="text-sm text-muted-foreground">No branch-locked invitations yet.</p> : <div className="divide-y">{invitations.data.invitations.map((i: { id: string; branch_id: string; role_code: string; job_title: string | null; label: string | null; expires_at: string; max_uses: number; use_count: number; invitee_mobile_masked: string | null; invitee_email_masked: string | null; status: string; created_at: string }) => (
            <article key={i.id} className="flex flex-wrap items-center justify-between gap-3 py-3 text-sm">
              <div className="min-w-0"><p className="font-medium">{i.label || titleLabel[(i.job_title ?? '') as JobTitle] || i.role_code}</p><p className="text-xs text-muted-foreground">{branches.find((b) => b.id === i.branch_id)?.name || 'Assigned branch'} · {i.invitee_email_masked || 'Email not bound'} · {i.invitee_mobile_masked || 'Mobile not bound'} · {i.status.replaceAll('_', ' ')} · created {new Date(i.created_at).toLocaleDateString()} · expires {new Date(i.expires_at).toLocaleDateString()}</p></div>
              {i.status === 'pending' || i.status === 'partially_used' ? <Button size="sm" variant="outline" disabled={revokeInvite.isPending} onClick={() => revokeInvite.mutate(i.id)}><Ban className="mr-1 size-3" />Revoke</Button> : null}
            </article>
          ))}</div>}
          <div className="mt-5 border-t pt-4">
            <h5 className="mb-1 text-sm font-semibold">Earlier invitations</h5>
            <p className="mb-2 text-xs text-muted-foreground">Existing invitations from the previous staff-invite flow remain valid and manageable here.</p>
            {!legacyInvitations.length ? <p className="text-sm text-muted-foreground">No earlier invitations.</p> : <div className="divide-y">{legacyInvitations.map((i) => {
              const status = i.accepted_at ? 'Accepted' : i.revoked_at ? 'Revoked' : new Date(i.expires_at).getTime() <= Date.now() ? 'Expired' : 'Pending';
              const open = !i.accepted_at && !i.revoked_at;
              return <article key={i.id} className="flex flex-wrap items-center justify-between gap-3 py-3 text-sm">
                <div className="min-w-0"><p className="break-all font-medium">{i.invitee_name ? `${i.invitee_name} · ` : ''}{i.mobile ?? i.email ?? 'Invitee not identified'}</p><p className="text-xs text-muted-foreground">{(i.job_title && jobTitles[i.job_title as JobTitle]?.label) || i.role_code} · {status} · created {new Date(i.created_at).toLocaleDateString()} · expires {new Date(i.expires_at).toLocaleDateString()}</p></div>
                {open && <div className="flex flex-wrap items-center gap-2">
                  <select aria-label={`Change invited role for ${i.invitee_name || i.mobile || i.email || i.id}`} className="h-9 rounded-md border bg-card px-2 text-sm" value={i.job_title ?? ''} disabled={legacyActionsPending} onChange={(e) => { const next = e.target.value as JobTitle; if (next) onLegacyChangeRole?.(i.id, next); }}>
                    {!i.job_title && <option value="" disabled>{i.role_code}</option>}{legacyTitles.map((t) => <option key={t} value={t}>{jobTitles[t].label}</option>)}
                  </select>
                  {i.mobile && <Button size="sm" variant="outline" disabled={legacyActionsPending} onClick={() => onLegacyReissue?.(i.id, i.mobile!)}>New link</Button>}
                  <Button size="sm" variant="ghost" disabled={legacyActionsPending} onClick={() => onLegacyRevoke?.(i.id)}><Ban className="mr-1 size-3" />Revoke</Button>
                </div>}
              </article>;
            })}</div>}
            {legacyInviteLink && <div className="mt-3 rounded-lg border p-3">
              <p className="mb-2 text-sm font-medium">New link for the earlier invitation</p>
              <input aria-label="New earlier invitation link" readOnly className="h-10 w-full rounded-md border bg-background px-2 text-xs" value={legacyInviteLink} />
              <div className="mt-2 flex flex-wrap gap-2">
                <Button size="sm" variant="outline" onClick={() => { void navigator.clipboard.writeText(legacyInviteLink); }}>Copy link</Button>
                <Button size="sm" variant="outline" onClick={() => { window.open(`https://wa.me/?text=${encodeURIComponent(`Join our business on Sutra: ${legacyInviteLink}`)}`, '_blank', 'noopener,noreferrer'); }}>Share on WhatsApp</Button>
              </div>
            </div>}
          </div>
        </div>
        <div className="rounded-xl border p-4 md:p-5">
          <div className="mb-3 flex items-center gap-2"><ClipboardList className="size-4 text-primary" /><h4 className="font-semibold">Access activity</h4></div>
          {audit.isPending ? <p className="text-sm text-muted-foreground">Loading activity…</p> : audit.error ? <p role="alert" className="text-sm text-destructive">Activity could not be loaded.</p> : !(audit.data?.entries.length) ? <p className="text-sm text-muted-foreground">No delegation or invitation activity yet.</p> : <ul className="divide-y">{audit.data.entries.map((entry: { id: number; actor: string; action: string; created_at: string }) => <li key={entry.id} className="py-2 text-sm"><p className="font-medium">{entry.action.replaceAll('.', ' ')}</p><p className="text-xs text-muted-foreground">{entry.actor} · {new Date(entry.created_at).toLocaleString()}</p></li>)}</ul>}
        </div>
        </div>
      </details>
      </>}
      {viewMode !== 'employees' && !isBranchManager && <details name="team-access-sections" className="rounded-xl border p-4 md:p-5">
        <summary className="flex cursor-pointer list-none items-center justify-between gap-3 font-semibold [&::-webkit-details-marker]:hidden"><span className="flex items-center gap-2"><ShieldCheck className="size-4 text-primary" />Role permissions</span><span className="text-xs font-normal text-muted-foreground">Configure the standard access for each position</span></summary>
        <div className="mt-4"><RolePermissions businessId={businessId} isOwner={isOwner} /></div>
      </details>}
    </section>
  );
}
