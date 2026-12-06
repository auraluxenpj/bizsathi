import { useState } from 'react';
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { useServerFn } from '@tanstack/react-start';
import { Button } from '@/components/ui/button';
import { createHrmDraftEmployee, createHrmDraftEmployeeInvitation, getHrmDraftEmployees } from '@/lib/hrm-draft-employees.functions';
import { jobTitles, type JobTitle } from '@/lib/job-titles';
import { normalizeLoginMobile } from '@/lib/login-identifier';

type BranchOption = { id: string; name: string; code?: string | null };
type DraftEmployee = {
  id: string; full_name: string; employee_number: string; designation: string | null;
  department: string | null; branch_id: string | null; profile_status: string;
  job_title: string | null; authority_role_code: string; joining_date: string | null; email: string | null; phone: string | null;
  onboarding_status: string; responsibilities?: string[] | null;
};
type DraftEmployeeInput = {
  businessId: string; fullName: string; employeeNumber: string; branchId: string;
  jobTitle: JobTitle; authorityRoleCode: 'admin'|'accountant'|'branch_manager'|'staff'|'viewer'; employmentType: 'full_time'|'part_time'|'contract'|'temporary'|'intern';
  designation: string; department: string; joiningDate: string; email: string; phone: string;
  responsibilities: string[];
};
const field = 'mt-1 h-10 w-full rounded-md border bg-background px-3 text-sm';
const positions: JobTitle[] = ['manager','branch_manager','accountant','department_manager','sales_person','stock_manager','entry_person'];
const authorityRoles = [{value:'staff',label:'Staff — operational access'},{value:'viewer',label:'Viewer — read only'},{value:'accountant',label:'Accountant — financial authority'},{value:'branch_manager',label:'Branch Manager — branch authority'},{value:'admin',label:'Administrator — business administration'}] as const;
const departments = ['Store Operations','Retail Sales','Inventory & Stock','Finance & Accounts','Human Resources','Customer Service','Logistics','Administration','Security','Other'];
const responsibilities = [
  'Open and close store','Customer assistance and sales','Billing and cash handling','Product display and merchandising',
  'Stock receiving and verification','Inventory counting and stock transfers','Purchase coordination','Daily sales reporting',
  'Staff scheduling and attendance','Leave coordination','Cash reconciliation and deposits','Customer complaints and returns',
  'Store cleanliness and safety','Branch operations and supervision','Vendor coordination','Payroll input and attendance review',
];

export function HrmDraftEmployeeProfiles({ businessId, branches, isAdmin }: { businessId: string; branches: BranchOption[]; isAdmin: boolean }) {
  const client = useQueryClient();
  const load = useServerFn(getHrmDraftEmployees);
  const save = useServerFn(createHrmDraftEmployee);
  const sendInvite = useServerFn(createHrmDraftEmployeeInvitation);
  const [error, setError] = useState('');
  const [message, setMessage] = useState('');
  const [inviteLink, setInviteLink] = useState('');
  const [inviteEmployee, setInviteEmployee] = useState('');
  const [invitePhone, setInvitePhone] = useState('');
  const query = useQuery({
    queryKey: ['hrm-draft-employees', businessId],
    queryFn: async () => await load({ data: { businessId } }) as DraftEmployee[],
    enabled: Boolean(businessId && isAdmin),
  });
  const refresh = () => { void client.invalidateQueries({ queryKey: ['hrm-draft-employees', businessId] }); };
  const mutation = useMutation({
    mutationFn: (payload: DraftEmployeeInput) => save({ data: payload }),
    onSuccess: () => {
      setError('');
      setMessage('Employee profile saved. No login or application access has been created yet.');
      refresh();
    },
    onError: (e: Error) => { setMessage(''); setError(e.message); },
  });
  const inviteMutation = useMutation({
    mutationFn: (draftId: string) => sendInvite({ data: { businessId, draftId } }),
    onSuccess: (result, draftId) => {
      setError('');
      setMessage('HR confirmation recorded. Share the private invitation link with the employee.');
      setInviteLink(`${window.location.origin}${result.path}`);
      setInvitePhone(query.data?.find(row => row.id === draftId)?.phone ?? '');
      refresh();
    },
    onError: (e: Error) => { setMessage(''); setError(e.message); },
  });
  if (!isAdmin) return null;
  return <section className="rounded-xl border p-4 md:p-5 space-y-4">
    <div><h2 className="font-semibold">Employee onboarding</h2><p className="mt-1 text-sm text-muted-foreground">Create the HR profile first. Position controls day-to-day application permissions; authority role controls approval and administrative powers. HR confirmation generates a secure, single-use invitation link for you to share with the employee. The employee must verify email and mobile, set a password and accept before access is scheduled.</p></div>
    {message && <p role="status" className="text-sm text-green-700">{message}</p>}
    {error && <p role="alert" className="text-sm text-destructive">{error}</p>}
    {inviteLink && <div className="rounded-lg border bg-muted/30 p-3 space-y-2">
      <p className="text-sm font-medium">Private employee invitation</p>
      <input aria-label="Employee invitation link" readOnly value={inviteLink} className={field}/>
      <div className="flex flex-wrap gap-2">
        {normalizeLoginMobile(invitePhone) && <Button asChild type="button" size="sm" variant="outline"><a href={`https://wa.me/977${normalizeLoginMobile(invitePhone)}?text=${encodeURIComponent(`You are invited to join Auraluxe on BizSathi. Please open this secure, personal invitation link to verify your details, set your password and accept: ${inviteLink}`)}`} target="_blank" rel="noopener noreferrer">Share via WhatsApp</a></Button>}
        <Button type="button" size="sm" onClick={async () => { try { await navigator.clipboard.writeText(inviteLink); setMessage('Invitation link copied.'); } catch { setMessage('Select and copy the invitation link manually.'); } }}>Copy invitation link</Button>
        <Button type="button" size="sm" variant="outline" onClick={() => setInviteLink('')}>Close</Button>
      </div>
    </div>}
    <form className="grid gap-3 sm:grid-cols-2 lg:grid-cols-3" onSubmit={event => {
      event.preventDefault();
      const fd = new FormData(event.currentTarget);
      const title = String(fd.get('jobTitle') || 'sales_person') as JobTitle;
      mutation.mutate({
        businessId, fullName: String(fd.get('fullName') || ''), employeeNumber: String(fd.get('employeeNumber') || ''),
        authorityRoleCode: String(fd.get('authorityRoleCode') || 'staff') as DraftEmployeeInput['authorityRoleCode'],
        branchId: String(fd.get('branchId') || ''), jobTitle: title,
        employmentType: String(fd.get('employmentType') || 'full_time') as DraftEmployeeInput['employmentType'],
        designation: jobTitles[title].label, department: String(fd.get('department') || ''),
        joiningDate: String(fd.get('joiningDate') || ''),
        email: String(fd.get('email') || ''), phone: String(fd.get('phone') || ''),
        responsibilities: fd.getAll('responsibilities').map(String),
      });
      event.currentTarget.reset();
    }}>
      <label className="text-sm font-medium">Full name<input required name="fullName" className={field} placeholder="Employee full name" maxLength={120}/></label>
      <label className="text-sm font-medium">Employee number<input required name="employeeNumber" className={field} placeholder="e.g. AL-NPJ-001" maxLength={24}/></label>
      <label className="text-sm font-medium">Branch<select required name="branchId" defaultValue={branches[0]?.id ?? ''} className={field}><option value="">Select branch</option>{branches.map(b=><option key={b.id} value={b.id}>{b.name}</option>)}</select></label>
      <label className="text-sm font-medium">Application position<select required name="jobTitle" defaultValue="sales_person" className={field}>{positions.map(role=><option key={role} value={role}>{jobTitles[role].label}</option>)}</select></label>
      <label className="text-sm font-medium">Authority role<select required name="authorityRoleCode" defaultValue="staff" className={field}>{authorityRoles.map(role=><option key={role.value} value={role.value}>{role.label}</option>)}</select></label>
      <label className="text-sm font-medium">Department<select name="department" defaultValue="Store Operations" className={field}>{departments.map(dept=><option key={dept} value={dept}>{dept}</option>)}</select></label>
      <label className="text-sm font-medium">Employment type<select name="employmentType" defaultValue="full_time" className={field}><option value="full_time">Full time</option><option value="part_time">Part time</option><option value="contract">Contract</option><option value="temporary">Temporary</option><option value="intern">Intern</option></select></label>
      <label className="text-sm font-medium">Joining date<input required type="date" name="joiningDate" className={field}/></label>
      <label className="text-sm font-medium">Email<input required type="email" name="email" placeholder="Employee email" className={field} maxLength={254}/></label>
      <label className="text-sm font-medium">Nepal mobile<input required name="phone" type="tel" placeholder="96 / 97 / 98 series (10 digits)" className={field} maxLength={30}/></label>
      <fieldset className="sm:col-span-2 lg:col-span-3 rounded-lg border p-3">
        <legend className="px-1 text-sm font-semibold">Responsibilities</legend>
        <p className="mb-3 text-xs text-muted-foreground">HR job duties only; application permissions are controlled separately by the selected position and authority role.</p>
        <div className="grid gap-2 sm:grid-cols-2 lg:grid-cols-3">{responsibilities.map(item=><label key={item} className="flex items-start gap-2 text-sm font-normal"><input type="checkbox" name="responsibilities" value={item} className="mt-1"/><span>{item}</span></label>)}</div>
      </fieldset>
      <div className="flex items-end"><Button type="submit" disabled={mutation.isPending}>{mutation.isPending ? 'Saving…' : 'Save employee profile'}</Button></div>
    </form>
    <div className="border-t pt-4"><h3 className="text-sm font-semibold">Onboarding status</h3>
      {query.isPending ? <p className="py-4 text-sm text-muted-foreground">Loading employee profiles…</p> : query.error ? <p role="alert" className="py-3 text-sm text-destructive">{(query.error as Error).message}</p> : query.data?.length ? <><div className="mt-2 space-y-3 md:hidden" data-testid="hrm-onboarding-mobile-cards">{query.data.map(row=><article key={row.id} className="rounded-xl border bg-card p-3 shadow-sm">
        <div className="flex items-start justify-between gap-3">
          <div className="min-w-0"><h4 className="break-words font-semibold">{row.full_name}</h4><p className="mt-1 font-mono text-xs text-muted-foreground">{row.employee_number}</p></div>
          <span className="shrink-0 rounded-full border bg-muted px-2.5 py-1 text-xs font-medium capitalize">{(row.onboarding_status || 'draft').replace('_',' ')}</span>
        </div>
        <dl className="mt-3 grid grid-cols-2 gap-x-3 gap-y-3 text-sm">
          <div className="min-w-0"><dt className="text-xs text-muted-foreground">Position</dt><dd className="mt-0.5 break-words">{row.job_title && row.job_title in jobTitles ? jobTitles[row.job_title as JobTitle].label : row.designation || '—'}</dd></div>
          <div className="min-w-0"><dt className="text-xs text-muted-foreground">Authority role</dt><dd className="mt-0.5 break-words">{authorityRoles.find(role=>role.value===row.authority_role_code)?.label || 'Staff'}</dd></div>
          <div className="min-w-0"><dt className="text-xs text-muted-foreground">Department</dt><dd className="mt-0.5 break-words">{row.department || '—'}</dd></div>
          <div className="min-w-0"><dt className="text-xs text-muted-foreground">Branch</dt><dd className="mt-0.5 break-words">{branches.find(b=>b.id===row.branch_id)?.name || 'Unassigned'}</dd></div>
          <div className="min-w-0"><dt className="text-xs text-muted-foreground">Joining date</dt><dd className="mt-0.5">{row.joining_date || 'Not set'}</dd></div>
          <div className="col-span-2 min-w-0"><dt className="text-xs text-muted-foreground">Email</dt><dd className="mt-0.5 break-all">{row.email || '—'}</dd></div>
        </dl>
        <div className="mt-3 border-t pt-3">
          {['draft','invited','revoked'].includes(row.onboarding_status || 'draft')
            ? <Button className="min-h-11 w-full" size="sm" variant="outline" disabled={inviteMutation.isPending} onClick={() => { if (row.onboarding_status==='invited' && !window.confirm('Reissuing will invalidate the previous unused invitation link. Continue?')) return; setInviteEmployee(row.id); inviteMutation.mutate(row.id); }}>
                {inviteMutation.isPending && inviteEmployee===row.id ? 'Preparing…' : row.onboarding_status==='invited' ? 'Reissue invite' : 'Confirm & invite'}
              </Button>
            : row.onboarding_status==='accepted'
              ? <span className="text-sm text-muted-foreground">Access scheduled</span>
              : row.onboarding_status==='active'
                ? <span className="text-sm text-green-700">Access active</span>
                : <span className="text-sm text-muted-foreground">HR review required</span>}
        </div>
      </article>)}</div>
      <div className="mt-2 hidden overflow-x-auto md:block" data-testid="hrm-onboarding-table-wrap"><table className="w-full min-w-[900px] text-left text-sm"><thead className="bg-muted/50 text-xs text-muted-foreground"><tr>{['Name','Employee ID','Position','Authority role','Department','Branch','Joining date','Email','Status','Action'].map(x=><th key={x} className="px-3 py-2 font-medium">{x}</th>)}</tr></thead><tbody className="divide-y">{query.data.map(row=><tr key={row.id}>
        <td className="px-3 py-3 font-medium">{row.full_name}</td>
        <td className="px-3 py-3 font-mono text-xs">{row.employee_number}</td>
        <td className="px-3 py-3">{row.job_title && row.job_title in jobTitles ? jobTitles[row.job_title as JobTitle].label : row.designation || '—'}</td>
        <td className="px-3 py-3">{authorityRoles.find(role=>role.value===row.authority_role_code)?.label || 'Staff'}</td>
        <td className="px-3 py-3">{row.department || '—'}</td>
        <td className="px-3 py-3">{branches.find(b=>b.id===row.branch_id)?.name || 'Unassigned'}</td>
        <td className="px-3 py-3">{row.joining_date || 'Not set'}</td>
        <td className="px-3 py-3">{row.email || '—'}</td>
        <td className="px-3 py-3 capitalize">{(row.onboarding_status || 'draft').replace('_',' ')}</td>
        <td className="px-3 py-3">{['draft','invited','revoked'].includes(row.onboarding_status || 'draft')
          ? <Button size="sm" variant="outline" disabled={inviteMutation.isPending} onClick={() => { if (row.onboarding_status==='invited' && !window.confirm('Reissuing will invalidate the previous unused invitation link. Continue?')) return; setInviteEmployee(row.id); inviteMutation.mutate(row.id); }}>
              {inviteMutation.isPending && inviteEmployee===row.id ? 'Preparing…' : row.onboarding_status==='invited' ? 'Reissue invite' : 'Confirm & invite'}
            </Button>
          : row.onboarding_status==='accepted'
            ? <span className="text-xs text-muted-foreground">Access scheduled</span>
            : row.onboarding_status==='active'
              ? <span className="text-xs text-green-700">Access active</span>
              : <span className="text-xs text-muted-foreground">HR review required</span>}
        </td>
      </tr>)}</tbody></table></div></> : <p className="py-3 text-sm text-muted-foreground">No employee profiles have been created yet.</p>}
    </div>
  </section>;
};