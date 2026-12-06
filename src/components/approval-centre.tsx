import { useMemo, useState } from 'react';
import { useQuery, useQueryClient, useSuspenseQuery } from '@tanstack/react-query';
import { useServerFn } from '@tanstack/react-start';
import { Check, Clock3, Play, ShieldCheck, X } from 'lucide-react';
import { toast } from 'sonner';
import { Badge } from '@/components/ui/badge';
import { Button } from '@/components/ui/button';
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from '@/components/ui/card';
import { Textarea } from '@/components/ui/textarea';
import { businessQuery } from '@/lib/inventory-queries';
import { useCan } from '@/lib/permission-checklist';
import {
  decideApprovalInboxRequest,
  executeApprovalInboxRequest,
  getApprovalInbox,
  type ApprovalInboxRow,
} from '@/lib/approval-centre.functions';

type Filter = 'pending' | 'approved' | 'history' | 'all';

const actionLabels: Record<string, string> = {
  quotation_edit: 'Quotation edit',
  customer_edit: 'Customer contact edit',
  customer_delete: 'Customer deactivation',
  customer_credit_limit_edit: 'Customer credit-limit edit',
  supplier_edit: 'Supplier contact edit',
  supplier_delete: 'Supplier deactivation',
  vehicle_edit: 'Vehicle details edit',
  vehicle_deactivate: 'Vehicle deactivation',
  driver_edit: 'Driver details edit',
  driver_deactivate: 'Driver deactivation',
  activity_edit: 'Vehicle activity edit',
  activity_void: 'Vehicle activity void',
  loan_edit: 'Vehicle loan edit',
  loan_void: 'Vehicle loan void',
  emi_edit: 'EMI record edit',
  emi_void: 'EMI record void',
};

function sourceLabel(row: ApprovalInboxRow) {
  const s = row.source_snapshot ?? {};
  if (row.action_code === 'quotation_edit') {
    const customer = s.customer as Record<string, unknown> | undefined;
    return [s.reference, customer?.name].filter(Boolean).join(' · ') || 'Quotation ' + row.source_record_id.slice(0, 8);
  }
  const vehicle = [s.registration_number, s.make_model].filter(Boolean).join(' · ');
  if (vehicle) return vehicle;
  if (s.name) return String(s.name);
  if (s.full_name) return String(s.full_name);
  if (s.activity_type) return [s.activity_type, s.activity_date].filter(Boolean).join(' · ');
  if (s.lender) return String(s.lender);
  if (s.payment_date) return 'EMI · ' + String(s.payment_date);
  return 'Record ' + row.source_record_id.slice(0, 8);
}

function valueLabel(value: unknown) {
  if (value === null || value === undefined || value === '') return '—';
  if (typeof value === 'object') return JSON.stringify(value);
  return String(value);
}

function sourceValue(row: ApprovalInboxRow, key: string) {
  const source = row.source_snapshot ?? {};
  if (row.action_code !== 'quotation_edit') return source[key];
  const keys: Record<string, string> = {
    businessId: 'business_id', branchId: 'branch_id', partyId: 'party_id',
    date: 'quotation_date', expiresOn: 'expires_on',
  };
  if (key === 'mobile') return (source.customer as Record<string, unknown> | undefined)?.phone;
  return source[keys[key] ?? key];
}

function changedFields(row: ApprovalInboxRow) {
  if (!row.proposed_snapshot) return [];
  return Object.entries(row.proposed_snapshot).filter(([key, value]) =>
    JSON.stringify(sourceValue(row, key) ?? null) !== JSON.stringify(value ?? null),
  );
}

function requestStatus(row: ApprovalInboxRow) {
  if (row.execution_outcome === 'executed') return 'Completed';
  if (row.execution_outcome) return 'Execution ' + row.execution_outcome;
  if (row.decision === 'approved') return 'Approved · awaiting execution';
  if (row.decision === 'rejected') return 'Rejected';
  return 'Pending review';
}

export function ApprovalCentre() {
  const { data: businesses } = useSuspenseQuery(businessQuery);
  const business = businesses[0];
  const businessId = business?.id ?? '';
  const can = useCan(businessId);
  const canView = can('expenses.view');
  const canEdit = can('expenses.edit');
  const reviewerAuthority = (business?.effectiveRank ?? 0) >= 80;
  const client = useQueryClient();
  const load = useServerFn(getApprovalInbox);
  const decide = useServerFn(decideApprovalInboxRequest);
  const execute = useServerFn(executeApprovalInboxRequest);
  const [filter, setFilter] = useState<Filter>('pending');
  const [reasons, setReasons] = useState<Record<string, string>>({});
  const [busy, setBusy] = useState('');

  const query = useQuery({
    queryKey: ['approval-centre', businessId],
    queryFn: () => load({ data: { businessId } }),
    enabled: !!businessId && canView,
    retry: false,
  });
  const rows = query.data?.rows ?? [];
  const counts = useMemo(() => ({
    pending: rows.filter(row => row.decision === 'pending').length,
    approved: rows.filter(row => row.decision === 'approved' && !row.execution_id).length,
    completed: rows.filter(row => row.execution_outcome === 'executed').length,
    rejected: rows.filter(row => row.decision === 'rejected').length,
  }), [rows]);
  const visibleRows = rows.filter(row => {
    if (filter === 'pending') return row.decision === 'pending';
    if (filter === 'approved') return row.decision === 'approved' && !row.execution_id;
    if (filter === 'history') return row.execution_id !== null || row.decision === 'rejected' || !!row.execution_outcome;
    return true;
  });

  async function refresh() {
    await client.invalidateQueries({ queryKey: ['approval-centre', businessId] });
  }

  async function submitDecision(row: ApprovalInboxRow, decision: 'approved' | 'rejected') {
    const reason = (reasons[row.request_id] ?? '').trim();
    if (reason.length < 3) {
      toast.error('Enter a decision reason (at least 3 characters).');
      return;
    }
    setBusy(row.request_id);
    try {
      await decide({ data: { requestId: row.request_id, decision, reason } });
      toast.success(decision === 'approved' ? 'Approval recorded. The approved change is ready for execution.' : 'Request rejected.');
      setReasons(current => ({ ...current, [row.request_id]: '' }));
      await refresh();
    } catch (error) {
      toast.error(error instanceof Error ? error.message : 'Could not record the approval decision.');
      await refresh();
    } finally {
      setBusy('');
    }
  }

  async function executeApproved(row: ApprovalInboxRow) {
    setBusy(row.request_id);
    try {
      await execute({ data: { businessId, requestId: row.request_id } });
      toast.success('Approved change executed.');
      await refresh();
    } catch (error) {
      toast.error(error instanceof Error ? error.message : 'Could not execute the approved change.');
      await refresh();
    } finally {
      setBusy('');
    }
  }

  if (!businessId) return <div className="p-6 text-sm text-muted-foreground">No business workspace is linked to this account.</div>;
  if (!canView) return <div className="p-6 text-sm text-muted-foreground">You do not have permission to view approval requests.</div>;

  return <main className="space-y-5 p-4 md:p-6">
    <div className="flex flex-wrap items-start justify-between gap-3">
      <div>
        <div className="flex items-center gap-2"><ShieldCheck className="size-5 text-primary"/><h1 className="text-2xl font-semibold tracking-tight">Approval Centre</h1></div>
        <p className="mt-1 text-sm text-muted-foreground">Review controlled customer, supplier, quotation, vehicle, driver and unposted vehicle-financial corrections. Approval and execution remain separate audited steps.</p>
      </div>
      <Button variant="outline" onClick={() => void refresh()} disabled={query.isFetching}>Refresh</Button>
    </div>

    <div className="grid gap-3 sm:grid-cols-2 xl:grid-cols-4">
      <Card><CardHeader className="pb-2"><CardDescription>Pending review</CardDescription><CardTitle className="text-2xl tabular-nums">{counts.pending}</CardTitle></CardHeader></Card>
      <Card><CardHeader className="pb-2"><CardDescription>Approved · not executed</CardDescription><CardTitle className="text-2xl tabular-nums">{counts.approved}</CardTitle></CardHeader></Card>
      <Card><CardHeader className="pb-2"><CardDescription>Completed</CardDescription><CardTitle className="text-2xl tabular-nums">{counts.completed}</CardTitle></CardHeader></Card>
      <Card><CardHeader className="pb-2"><CardDescription>Rejected</CardDescription><CardTitle className="text-2xl tabular-nums">{counts.rejected}</CardTitle></CardHeader></Card>
    </div>

    <Card>
      <CardHeader>
        <div className="flex flex-wrap items-center justify-between gap-3">
          <div><CardTitle className="text-base">Approval requests</CardTitle><CardDescription className="mt-1">Only requests covered by an active, tested domain adapter are shown here.</CardDescription></div>
          <div className="flex flex-wrap gap-1">
            {(['pending','approved','history','all'] as Filter[]).map(value => <Button key={value} size="sm" variant={filter===value?'default':'outline'} onClick={() => setFilter(value)}>{value==='pending'?'Pending':value==='approved'?'Approved':value==='history'?'History':'All'}</Button>)}
          </div>
        </div>
      </CardHeader>
      <CardContent className="space-y-3">
        {query.isPending ? <p className="py-8 text-center text-sm text-muted-foreground">Loading approval requests…</p>
          : query.error ? <div className="rounded-lg border border-destructive/30 p-4 text-sm text-destructive" role="alert">{query.error.message}</div>
          : visibleRows.length===0 ? <p className="py-8 text-center text-sm text-muted-foreground">No requests in this view.</p>
          : visibleRows.map(row => {
            const status = requestStatus(row);
            const isPending = row.decision === 'pending';
            const awaitingExecution = row.decision === 'approved' && !row.execution_id;
            const partyPermission = row.action_code.startsWith('customer_') ? 'customers' : row.action_code.startsWith('supplier_') ? 'suppliers' : null;
            const actionPermission = partyPermission
              ? row.action_code.endsWith('_delete') ? can(`${partyPermission}.delete`) && can(`${partyPermission}.edit`) : can(`${partyPermission}.edit`)
              : row.action_code === 'quotation_edit' ? can('sales.edit') : canEdit;
            const canReviewThis = reviewerAuthority && actionPermission && isPending && row.requested_by !== query.data?.userId;
            const canExecuteThis = reviewerAuthority && actionPermission && awaitingExecution && row.decided_by === query.data?.userId;
            const fields = changedFields(row);
            return <article key={row.request_id} className="rounded-xl border bg-card p-4">
              <div className="flex flex-wrap items-start justify-between gap-3">
                <div className="min-w-0">
                  <p className="font-semibold">{actionLabels[row.action_code] ?? row.action_code.replaceAll('_',' ')}</p>
                  <p className="mt-1 text-sm text-muted-foreground">{sourceLabel(row)}</p>
                  <p className="mt-1 text-xs text-muted-foreground">Requested {new Date(row.requested_at).toLocaleString()}</p>
                </div>
                <Badge variant={row.execution_outcome==='executed'?'default':row.decision==='rejected'?'destructive':row.decision==='approved'?'secondary':'outline'}>{status}</Badge>
              </div>
              <div className="mt-3 rounded-lg bg-muted/50 p-3">
                <p className="text-xs font-medium uppercase tracking-wide text-muted-foreground">Request reason</p>
                <p className="mt-1 whitespace-pre-wrap text-sm">{row.reason}</p>
              </div>
              {fields.length>0 ? <div className="mt-3 overflow-x-auto rounded-lg border">
                <table className="w-full min-w-[420px] text-sm"><thead><tr className="bg-muted/50 text-left"><th className="p-2 font-medium">Field</th><th className="p-2 font-medium">Current</th><th className="p-2 font-medium">Proposed</th></tr></thead>
                  <tbody>{fields.map(([key,value])=><tr key={key} className="border-t"><td className="p-2 capitalize">{key.replaceAll('_',' ')}</td><td className="max-w-[220px] truncate p-2">{valueLabel(row.source_snapshot?.[key])}</td><td className="max-w-[220px] truncate p-2">{valueLabel(value)}</td></tr>)}</tbody>
                </table>
              </div> : row.operation==='delete' ? <p className="mt-3 text-sm text-muted-foreground">Requested deactivation or void of this record. The source-specific handler preserves the record and its audit history.</p> : null}
              {row.decision==='approved' && <p className="mt-3 text-xs text-muted-foreground">Approved {row.decided_at?new Date(row.decided_at).toLocaleString():''}{row.decided_by?' · reviewer '+row.decided_by.slice(0,8):''}</p>}
              {row.execution_outcome && row.execution_outcome!=='executed' && <p className="mt-2 text-sm text-amber-700 dark:text-amber-300">Execution outcome: {row.execution_outcome}. Source-specific follow-up is required; this screen will not bypass the handler.</p>}
              {canReviewThis && <div className="mt-4 space-y-2">
                <Textarea rows={2} value={reasons[row.request_id]??''} onChange={event=>setReasons(current=>({...current,[row.request_id]:event.target.value}))} placeholder="Decision reason (required)"/>
                <div className="flex flex-wrap gap-2">
                  <Button size="sm" onClick={()=>void submitDecision(row,'approved')} disabled={busy===row.request_id||!reasons[row.request_id]?.trim()}><Check className="mr-1 size-4"/>Approve</Button>
                  <Button size="sm" variant="destructive" onClick={()=>void submitDecision(row,'rejected')} disabled={busy===row.request_id||!reasons[row.request_id]?.trim()}><X className="mr-1 size-4"/>Reject</Button>
                </div>
              </div>}
              {canExecuteThis && <div className="mt-4"><Button size="sm" onClick={()=>void executeApproved(row)} disabled={busy===row.request_id}><Play className="mr-1 size-4"/>Execute approved change</Button><p className="mt-1 text-xs text-muted-foreground">Only the approving reviewer can execute this request.</p></div>}
              {isPending && !canReviewThis && <p className="mt-3 flex items-center gap-2 text-xs text-muted-foreground"><Clock3 className="size-3.5"/>{row.requested_by===query.data?.userId?'Awaiting an independent reviewer.':'Your role does not have final approval authority for this request.'}</p>}
              {awaitingExecution && !canExecuteThis && <p className="mt-3 text-xs text-muted-foreground">Execution is restricted to the reviewer who approved this request.</p>}
            </article>;
          })}
      </CardContent>
    </Card>
    <p className="text-xs text-muted-foreground">Coverage is intentionally incremental. Inventory, HR, rental, bill-gallery and posted-ledger corrections are not presented as covered until their complete writer paths and source-specific handlers are validated.</p>
  </main>;
}
