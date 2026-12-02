import { useRef, useState } from 'react';
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { useServerFn } from '@tanstack/react-start';
import { Camera, FileText, Pencil, Trash2 } from 'lucide-react';
import { Button } from '@/components/ui/button';
import { Input } from '@/components/ui/input';
import { Dialog, DialogContent, DialogDescription, DialogHeader, DialogTitle } from '@/components/ui/dialog';
import { DualDateInput } from './dual-date-input';
import { WorkspacePage, type WorkspaceContext } from './workspace-page';
import { supabase } from '@/integrations/supabase/client';
import {
  executeBillDeleteChange, executeBillMetaChange, listBillRecordChangeRequests, registerBill,
  requestBillDelete, requestBillMetaChange, decideBillMetaChange, listBills,
} from '@/lib/workspace.functions';
import { billPath, checkBillFile, type BillRow, type BillType } from '@/lib/workspace-schemas';
import { formatBsAd, todayAd } from '@/lib/format';
import { compressImageToWebp } from '@/lib/image-compression';

function Viewer({ ctx, bill, mine, onClose, onSubmitted }: {
  ctx: WorkspaceContext; bill: BillRow; mine: boolean; onClose: () => void; onSubmitted: (operation: 'edit' | 'delete') => void;
}) {
  const request = useServerFn(requestBillMetaChange);
  const [caption, setCaption] = useState(bill.caption);
  const [date, setDate] = useState(bill.bill_date);
  const [reason, setReason] = useState('');
  const [deleteReason, setDeleteReason] = useState('');
  const [error, setError] = useState('');
  const editable = ctx.canWrite && (mine || ctx.canAdmin);
  const changed = caption !== bill.caption || date !== bill.bill_date;
  const deleting = useMutation({
    mutationFn: () => requestBillDelete({ data: {
      businessId: ctx.businessId, billId: bill.id, reason: deleteReason,
      idempotencyKey: crypto.randomUUID(),
    } }),
    onSuccess: () => { onSubmitted('delete'); onClose(); },
    onError: e => setError(e instanceof Error ? e.message : 'Could not submit the deletion request.'),
  });
  const saving = useMutation({
    mutationFn: () => request({ data: {
      businessId: ctx.businessId, billId: bill.id,
      proposed: {
        ...(caption !== bill.caption ? { caption } : {}),
        ...(date !== bill.bill_date ? { bill_date: date } : {}),
      },
      reason, idempotencyKey: crypto.randomUUID(),
    } }),
    onSuccess: () => { onSubmitted('edit'); onClose(); },
    onError: e => setError(e instanceof Error ? e.message : 'Could not submit the change request.'),
  });
  return <Dialog open onOpenChange={o => { if (!o) onClose(); }}>
    <DialogContent className="max-h-[90vh] overflow-y-auto sm:max-w-lg">
      <DialogHeader><DialogTitle>Bill</DialogTitle><DialogDescription>{formatBsAd(bill.bill_date)}</DialogDescription></DialogHeader>
      {bill.url ? (bill.mime_type === 'application/pdf'
        ? <Button asChild variant="outline" className="h-12"><a href={bill.url} target="_blank" rel="noreferrer"><FileText />Open PDF</a></Button>
        : <a href={bill.url} target="_blank" rel="noreferrer"><img src={bill.url} alt={bill.caption || 'Bill'} className="max-h-96 w-full rounded-lg border object-contain" /></a>)
        : <p className="text-sm text-muted-foreground">Preview unavailable. Try reloading.</p>}
      <div className="space-y-3">
        <label className="block text-sm">Caption<Input aria-label="Bill caption" className="mt-1 h-11" maxLength={200} disabled={!editable} value={caption} onChange={e => setCaption(e.target.value)} /></label>
        {editable && <DualDateInput value={date} onChange={setDate} label="Bill date" />}
        {editable && changed && <>
          <label className="block text-sm">Reason for change<Input aria-label="Reason for bill change" className="mt-1 h-11" maxLength={1000} value={reason} onChange={e => setReason(e.target.value)} placeholder="Explain why this bill metadata needs correction" /></label>
        </>}
        {error && <p role="alert" className="text-sm text-destructive">{error}</p>}
        {editable && <Button className="h-11 w-full" disabled={saving.isPending || !changed || reason.trim().length < 3} onClick={() => { setError(''); saving.mutate(); }}>
          <Pencil />{saving.isPending ? 'Submitting…' : 'Submit metadata change for approval'}
        </Button>}
        {!editable && <p className="text-xs text-muted-foreground">Only the uploader or an administrator can request metadata changes.</p>}
        {editable && <div className="space-y-2 rounded-lg border border-destructive/30 p-3">
          <label className="block text-sm">Reason to remove this bill
            <Input aria-label="Reason for bill deletion" className="mt-1 h-11" maxLength={1000} value={deleteReason} onChange={e => setDeleteReason(e.target.value)} placeholder="Explain why this bill should be removed" />
          </label>
          <Button variant="destructive" className="h-11 w-full" disabled={deleting.isPending || deleteReason.trim().length < 3} onClick={() => { setError(''); deleting.mutate(); }}>
            <Trash2 />{deleting.isPending ? 'Submitting…' : 'Request deletion approval'}
          </Button>
          <p className="text-xs text-muted-foreground">The bill stays available until an independent authority approves. Approved deletion hides the bill immediately and queues file removal with retryable cleanup.</p>
        </div>}
      </div>
    </DialogContent>
  </Dialog>;
}

function Body({ ctx }: { ctx: WorkspaceContext }) {
  const client = useQueryClient();
  const load = useServerFn(listBills);
  const register = useServerFn(registerBill);
  const listChanges = useServerFn(listBillRecordChangeRequests);
  const decide = useServerFn(decideBillMetaChange);
  const execute = useServerFn(executeBillMetaChange);
  const executeDelete = useServerFn(executeBillDeleteChange);
  const bills = useQuery({ queryKey: ['bills', ctx.businessId], queryFn: () => load({ data: { businessId: ctx.businessId } }) });
  const approvals = useQuery({
    queryKey: ['bill-change-requests', ctx.businessId],
    queryFn: () => listChanges({ data: { businessId: ctx.businessId } }),
    enabled: !!ctx.businessId,
  });
  const input = useRef<HTMLInputElement>(null);
  const [open, setOpen] = useState<BillRow | null>(null);
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState('');
  const [reviewReasons, setReviewReasons] = useState<Record<string, string>>({});

  const reviewMutation = useMutation({
    mutationFn: async (v: { requestId: string; operation: 'edit' | 'delete'; decision: 'approved' | 'rejected'; reason: string }) => {
      await decide({ data: v });
      if (v.decision === 'approved') {
        if (v.operation === 'delete') await executeDelete({ data: { requestId: v.requestId, idempotencyKey: crypto.randomUUID() } });
        else await execute({ data: { requestId: v.requestId, idempotencyKey: crypto.randomUUID() } });
      }
    },
    onSuccess: () => {
      setMessage('Bill approval decision recorded. If approved for deletion, file cleanup has been queued.');
      void approvals.refetch();
      void bills.refetch();
    },
    onError: e => { setMessage(e instanceof Error ? e.message : 'Approval could not be completed.'); void approvals.refetch(); },
  });
  const retryMutation = useMutation({
    mutationFn: (v: { requestId: string; operation: 'edit' | 'delete' }) => v.operation === 'delete'
      ? executeDelete({ data: { requestId: v.requestId, idempotencyKey: crypto.randomUUID() } })
      : execute({ data: { requestId: v.requestId, idempotencyKey: crypto.randomUUID() } }),
    onSuccess: () => { setMessage('Approved bill change executed.'); void approvals.refetch(); void bills.refetch(); },
    onError: e => { setMessage(e instanceof Error ? e.message : 'Approved change could not be executed.'); void approvals.refetch(); },
  });

  async function upload(files: FileList | null) {
    const file = files?.[0]; if (input.current) input.current.value = ''; if (!file) return;
    const problem = checkBillFile(file); if (problem) { setMessage(problem); return; }
    setBusy(true); setMessage('');
    try {
      let uploadFile = file;
      if (file.type.startsWith('image/')) uploadFile = await compressImageToWebp(file);
      const mimeType = uploadFile.type as BillType;
      const path = billPath(ctx.businessId, mimeType);
      const up = await supabase.storage.from('bills').upload(path, uploadFile, { contentType: mimeType, upsert: false });
      if (up.error) throw new Error('Upload was not allowed. Your role may not permit uploads.');
      try { await register({ data: { businessId: ctx.businessId, path, caption: file.name.replace(/\.[^.]+$/, '').slice(0, 200), billDate: todayAd(), mimeType, size: uploadFile.size } }); }
      catch (e) { await supabase.storage.from('bills').remove([path]); throw e; }
      setMessage(uploadFile.type === 'application/pdf' ? 'Bill uploaded.' : 'Bill photo compressed to WebP and uploaded.');
      await client.invalidateQueries({ queryKey: ['bills', ctx.businessId] });
    } catch (e) { setMessage(e instanceof Error ? e.message : 'Upload failed.'); }
    finally { setBusy(false); }
  }

  return <>
    <input ref={input} type="file" accept="image/jpeg,image/png,image/webp,application/pdf" capture="environment" className="sr-only" aria-label="Bill file" onChange={e => upload(e.target.files)} />
    {ctx.canWrite && <Button className="mt-5 h-12 w-full" disabled={busy} onClick={() => input.current?.click()}><Camera />{busy ? 'Uploading…' : 'Add bill photo or PDF'}</Button>}
    {message && <p role="status" className="mt-3 border-l-2 border-primary pl-3 text-sm">{message}</p>}
    {approvals.data && approvals.data.length > 0 && <section className="mt-5 rounded-xl border p-4">
      <div className="mb-3 flex items-center justify-between"><h2 className="brand text-lg">Bill change approvals</h2><span className="text-xs text-muted-foreground">{approvals.data.length} recent requests</span></div>
      <div className="divide-y">{approvals.data.map(r => {
        const canReview = ctx.canAdmin && r.requested_by !== bills.data?.userId && r.decision === 'pending';
        const canRetry = ctx.canAdmin && r.decided_by === bills.data?.userId && r.decision === 'approved' && !r.execution_outcome;
        const beforeCaption = String(r.source_snapshot.caption ?? 'Untitled bill');
        const afterCaption = String(r.proposed_snapshot?.caption ?? beforeCaption);
        const beforeDate = String(r.source_snapshot.bill_date ?? '');
        const afterDate = String(r.proposed_snapshot?.bill_date ?? beforeDate);
        return <article key={r.request_id} className="py-3">
          <div className="flex flex-wrap items-start justify-between gap-2">
            <div><p className="text-sm font-medium">{beforeCaption} · {r.operation === 'delete' ? 'Deletion request' : 'Metadata edit'}</p><p className="mt-1 text-xs text-muted-foreground">{r.reason}</p>
              <p className="mt-1 text-xs">Caption: {beforeCaption} → {afterCaption}</p>
              <p className="text-xs">Bill date: {beforeDate} → {afterDate}</p>
              {r.decision_reason && <p className="mt-1 text-xs text-muted-foreground">Review: {r.decision_reason}</p>}
              {r.operation === 'delete' && r.execution_outcome === 'executed' && <div className="mt-2 rounded-md bg-secondary/60 p-2 text-xs">
                <p>File cleanup: {r.cleanup_state ?? 'queued'}{r.cleanup_attempts ? ` · ${r.cleanup_attempts} attempt(s)` : ''}</p>
                {r.cleanup_error && <p className="mt-1 text-destructive">Last cleanup error: {r.cleanup_error}</p>}
                {r.cleanup_state === 'failed' && <p className="mt-1">The cleanup worker will retry automatically.</p>}
              </div>}
            </div>
            <span className="rounded bg-secondary px-2 py-1 text-xs">{r.execution_outcome ?? r.decision}</span>
          </div>
          {canReview && <div className="mt-3 flex flex-wrap gap-2">
            <Input aria-label="Bill approval or rejection reason" className="min-w-[220px] flex-1" placeholder="Review reason (required)" value={reviewReasons[r.request_id] ?? ''} onChange={e => setReviewReasons({ ...reviewReasons, [r.request_id]: e.target.value })} />
            <Button size="sm" disabled={reviewMutation.isPending || (reviewReasons[r.request_id] ?? '').trim().length < 3} onClick={() => reviewMutation.mutate({ requestId: r.request_id, operation: r.operation, decision: 'approved', reason: reviewReasons[r.request_id] })}>Approve & execute</Button>
            <Button size="sm" variant="outline" disabled={reviewMutation.isPending || (reviewReasons[r.request_id] ?? '').trim().length < 3} onClick={() => reviewMutation.mutate({ requestId: r.request_id, operation: r.operation, decision: 'rejected', reason: reviewReasons[r.request_id] })}>Reject</Button>
          </div>}
          {canRetry && <div className="mt-3"><Button size="sm" onClick={() => retryMutation.mutate({ requestId: r.request_id, operation: r.operation })} disabled={retryMutation.isPending}>Retry approved change</Button></div>}
          {r.execution_outcome === 'stale' && <p className="mt-2 text-xs text-destructive">The bill changed after this request. Submit a new request against the current record.</p>}
        </article>;
      })}</div>
    </section>}
    {bills.error ? <div className="py-8"><p role="alert" className="text-sm text-destructive">{bills.error.message}</p><Button className="mt-4" variant="outline" onClick={() => bills.refetch()}>Try again</Button></div>
      : bills.isPending ? <p role="status" className="py-8 text-sm">Loading bills…</p>
      : <ul className="mt-4 grid grid-cols-2 gap-3 sm:grid-cols-3">{bills.data.bills.map(b => <li key={b.id}><button type="button" className="block w-full overflow-hidden rounded-2xl border bg-card text-left hover:bg-secondary/40" onClick={() => setOpen(b)}>
          <span className="flex h-32 items-center justify-center bg-secondary/40">{b.url && b.mime_type !== 'application/pdf' ? <img src={b.url} alt={b.caption || 'Bill'} loading="lazy" className="size-full object-cover" /> : <FileText className="size-8 text-muted-foreground" />}</span>
          <span className="block p-3"><span className="block truncate text-sm font-medium">{b.caption || 'Untitled bill'}</span><span className="block text-xs text-muted-foreground">{formatBsAd(b.bill_date)}</span></span></button></li>)}
        {!bills.data.bills.length && <li className="col-span-full rounded-2xl border border-dashed px-4 py-12 text-center text-sm text-muted-foreground">{ctx.canWrite ? 'No bills yet. Photograph a bill to keep it here.' : 'No bills yet.'}</li>}</ul>}
    {open && <Viewer key={open.id} ctx={ctx} bill={open} mine={open.created_by === bills.data?.userId} onClose={() => setOpen(null)} onSubmitted={operation => { setMessage(operation === 'delete' ? 'Bill deletion request submitted for authority approval.' : 'Bill metadata change submitted for authority approval.'); void approvals.refetch(); }} />}
  </>;
}

export function BillGallery() {
  return <WorkspacePage title="Bill Gallery">{ctx => <Body ctx={ctx} />}</WorkspacePage>;
}
