import { useSearch, useNavigate, Link } from '@tanstack/react-router';
import { useEffect, useState } from 'react';
import { useMutation } from '@tanstack/react-query';
import { useServerFn } from '@tanstack/react-start';
import { Plus, Pencil, UsersRound, X, Download, ShieldCheck } from 'lucide-react';
import { Button } from '@/components/ui/button';
import { Input } from '@/components/ui/input';
import { InventoryWorkspace, useInventoryWorkspace } from './inventory-workspace';
import { useCan } from './permission-checklist';
import { saveParty } from '@/lib/inventory.functions';
import { requestPartyRecordChange } from '@/lib/party-approval.functions';
import { partyInput } from '@/lib/inventory-schemas';
import { makeCsv } from '@/lib/inventory-csv';
import { PartyImport } from './party-import';
import { downloadCsv } from '@/lib/download-csv';
import { customerLoyalty } from '@/lib/loyalty';

const blank = { name: '', phone: '', email: '', address: '', pan_vat_number: '', category: '', is_active: true };

export function Contacts() {
  const w = useInventoryWorkspace();
  const can = useCan(w.businessId);
  const save = useServerFn(saveParty);
  const requestChange = useServerFn(requestPartyRecordChange);
  const view = useSearch({ strict: false });
  const navigate = useNavigate();
  const kind = view.kind === 'supplier' ? 'supplier' : 'customer';
  const area = kind === 'supplier' ? 'suppliers' : 'customers';
  const canCreate = can(`${area}.create`);
  const canEdit = can(`${area}.edit`);
  const canDeactivate = can(`${area}.delete`) && canEdit;
  const setKind = (next: 'customer' | 'supplier') => {
    void navigate({ to: '/contacts', search: { kind: next }, replace: true });
  };
  const [search, setSearch] = useState('');
  const [open, setOpen] = useState(false);
  const [id, setId] = useState<string>();
  const [draft, setDraft] = useState(blank);
  const [status, setStatus] = useState('');
  const [catFilter, setCatFilter] = useState('');
  const [reason, setReason] = useState('');
  const [editRequestKey, setEditRequestKey] = useState('');
  const [deactivateTarget, setDeactivateTarget] = useState<string>();
  const [deactivateReason, setDeactivateReason] = useState('');
  const [deactivateRequestKey, setDeactivateRequestKey] = useState('');

  useEffect(() => {
    setOpen(false); setId(undefined); setDraft(blank); setStatus('');
    setReason(''); setEditRequestKey(''); setDeactivateTarget(undefined); setDeactivateReason(''); setDeactivateRequestKey('');
  }, [w.businessId]);

  const createMutation = useMutation({
    mutationFn: () => save({ data: partyInput.parse({ ...draft, businessId: w.businessId, kind }) }),
    onSuccess: () => {
      setOpen(false); setId(undefined); setDraft(blank); setStatus('Contact created.');
      w.inventory.refetch();
    },
    onError: error => setStatus(error.message),
  });

  const editMutation = useMutation({
    mutationFn: () => {
      const idempotencyKey = editRequestKey || crypto.randomUUID();
      if (!editRequestKey) setEditRequestKey(idempotencyKey);
      return requestChange({ data: {
        businessId: w.businessId, partyId: id!, operation: 'edit',
        proposed: {
          name: draft.name, phone: draft.phone, email: draft.email,
          address: draft.address, pan_vat_number: draft.pan_vat_number, category: draft.category,
        },
        reason, idempotencyKey,
      } });
    },
    onSuccess: result => {
      setOpen(false); setId(undefined); setReason(''); setEditRequestKey('');
      setStatus(result.status === 'legacy_saved'
        ? 'Contact updated under existing permissions; this save is not yet in approval history. Approval controls activate after the database rollout.'
        : 'Contact change request submitted. The existing contact remains unchanged until an authorized reviewer approves it.');
      w.inventory.refetch();
    },
    onError: error => setStatus(error.message),
  });

  const deactivateMutation = useMutation({
    mutationFn: () => {
      const idempotencyKey = deactivateRequestKey || crypto.randomUUID();
      if (!deactivateRequestKey) setDeactivateRequestKey(idempotencyKey);
      return requestChange({ data: {
        businessId: w.businessId, partyId: deactivateTarget!, operation: 'delete',
        reason: deactivateReason, idempotencyKey,
      } });
    },
    onSuccess: result => {
      setDeactivateTarget(undefined); setDeactivateReason(''); setDeactivateRequestKey('');
      setStatus(result.status === 'legacy_saved'
        ? 'Contact deactivated under existing permissions; this save is not yet in approval history. Approval controls activate after the database rollout.'
        : 'Contact deactivation request submitted. The contact remains active until an authorized reviewer approves it.');
      w.inventory.refetch();
    },
    onError: error => setStatus(error.message),
  });

  const rows = (w.inventory.data?.parties ?? []).filter(p => p.kind === kind);
  const catOf = (party: object) => String((party as { category?: string }).category ?? '');
  const categories = [...new Set(rows.map(catOf).filter(Boolean))].sort();
  const filtered = rows.filter(p =>
    `${p.name} ${p.phone} ${p.email} ${catOf(p)}`.toLowerCase().includes(search.toLowerCase())
    && (!catFilter || catOf(p) === catFilter),
  );

  return <InventoryWorkspace workspace={w} title="Customers & suppliers" active="/contacts">
    <div className="party-workspace-toolbar flex flex-col items-stretch justify-between gap-3 py-5 sm:flex-row sm:items-center sm:gap-4 sm:py-6">
      <div role="group" aria-label="Contact type" className="party-type-switch grid w-full grid-cols-2 gap-2 sm:flex sm:w-auto">
        {(['customer', 'supplier'] as const).map(value =>
          <Button key={value} className="min-h-11 w-full sm:w-auto" variant={kind === value ? 'secondary' : 'ghost'} aria-pressed={kind === value}
            onClick={() => { setKind(value); setOpen(false); setId(undefined); }}>
            {value === 'customer' ? 'Customers' : 'Suppliers'}
          </Button>,
        )}
      </div>
      <div className="party-toolbar-actions grid grid-cols-2 gap-2 sm:flex sm:flex-wrap">
        {can('expenses.view') && <Button asChild className="min-h-11 w-full" variant="outline"><Link to="/approvals"><ShieldCheck className="mr-1 size-4"/>Approval Centre</Link></Button>}
        <Button className="min-h-11 w-full" variant="outline" onClick={() => downloadCsv(`${kind}s.csv`, makeCsv(
          rows.map(({ name, phone, email, address, pan_vat_number, is_active }) => ({ name, phone, email, address, pan_vat_number, is_active })),
          ['name', 'phone', 'email', 'address', 'pan_vat_number', 'is_active'],
        ))}><Download/>Export</Button>
        {can('features.import') && canCreate && <PartyImport businessId={w.businessId} kind={kind} existing={rows} onDone={() => w.inventory.refetch()}/>}
        {canCreate && <Button className="min-h-11 w-full" onClick={() => { setDraft(blank); setId(undefined); setReason(''); setEditRequestKey(''); setOpen(true); }}><Plus/>Add {kind}</Button>}
      </div>
    </div>

    <div className="party-search-toolbar mb-5 grid grid-cols-1 gap-2 sm:flex sm:flex-wrap">
      <Input aria-label="Search contacts" className="h-11 w-full sm:max-w-xs" placeholder="Search name, phone, email or category" value={search} onChange={event => setSearch(event.target.value)}/>
      {categories.length > 0 && <select aria-label="Filter by category" className="h-11 w-full rounded-md border bg-card px-3 text-sm sm:w-auto" value={catFilter} onChange={event => setCatFilter(event.target.value)}>
        <option value="">All categories</option>{categories.map(category => <option key={category} value={category}>{category}</option>)}
      </select>}
    </div>
    {status && <p role="status" className="mb-5 border-l-2 border-primary pl-3 text-sm">{status}</p>}

    {open && (id ? canEdit : canCreate) && <section className="mb-6 rounded-xl border bg-card p-4 sm:rounded-none sm:border-x-0 sm:border-y sm:bg-transparent sm:p-0 sm:py-6">
      <div className="mb-5 flex justify-between">
        <h2 className="brand text-xl">{id ? 'Request edit for' : 'New'} {kind}</h2>
        <Button size="icon" className="min-h-11 min-w-11" variant="ghost" title="Close form" onClick={() => setOpen(false)}><X/></Button>
      </div>
      <form className="grid gap-4 sm:grid-cols-2 lg:grid-cols-3" onSubmit={event => {
        event.preventDefault();
        if (id) editMutation.mutate(); else createMutation.mutate();
      }}>
        {(['name', 'phone', 'email', 'address', 'pan_vat_number'] as const).map(key =>
          <label className="text-sm" key={key}>
            {{ name: 'Name', phone: 'Phone (optional)', email: 'Email (optional)', address: 'Address (optional)', pan_vat_number: 'PAN/VAT number (optional)' }[key]}
            <Input className="mt-1 min-h-11" type={key === 'email' ? 'email' : 'text'} required={key === 'name'} value={draft[key]} onChange={event => { setEditRequestKey(''); setDraft({ ...draft, [key]: event.target.value }); }}/>
          </label>,
        )}
        <label className="text-sm">Category / group (optional)
          <Input className="mt-1 min-h-11" list="party-categories" maxLength={60} placeholder="e.g. Wholesale, Retail" value={draft.category} onChange={event => { setEditRequestKey(''); setDraft({ ...draft, category: event.target.value }); }}/>
          <datalist id="party-categories">{categories.map(category => <option key={category} value={category}/>)}</datalist>
        </label>
        {!id && <label className="flex items-center gap-2 text-sm"><input type="checkbox" checked={draft.is_active} onChange={event => setDraft({ ...draft, is_active: event.target.checked })}/>Active contact</label>}
        {id && <label className="text-sm sm:col-span-2 lg:col-span-3">Reason for change request
          <Input required minLength={3} maxLength={1000} value={reason} onChange={event => { setEditRequestKey(''); setReason(event.target.value); }} placeholder="Explain why this contact needs to be corrected"/>
        </label>}
        <Button className="min-h-11 w-full sm:w-fit" disabled={createMutation.isPending || editMutation.isPending || (id !== undefined && reason.trim().length < 3)}>
          {id ? (editMutation.isPending ? 'Submitting…' : 'Submit for approval') : (createMutation.isPending ? 'Saving…' : 'Save contact')}
        </Button>
      </form>
    </section>}

    {!rows.length ? <section className="border-y py-16 text-center"><UsersRound className="mx-auto mb-4 size-9 text-muted-foreground"/><h2 className="brand text-xl">No {kind}s yet</h2></section>
      : <div className="party-contact-list space-y-3 border-0 sm:space-y-0 sm:divide-y sm:border-y">
        {filtered.map(party => <article key={party.id} className="party-contact-row grid min-w-0 gap-3 rounded-xl border bg-card px-4 py-4 sm:grid-cols-[1fr_1fr_auto] sm:rounded-none sm:border-0 sm:px-0 sm:py-5">
          <div>
            <h2 className="font-medium">{party.name}{catOf(party) && <span className="ml-2 rounded bg-secondary px-1.5 py-0.5 text-[11px] font-normal text-secondary-foreground">{catOf(party)}</span>}</h2>
            <p className="mt-1 break-words text-xs text-muted-foreground">{party.address || 'No address'} · {party.is_active ? 'Active' : 'Inactive'}</p>
          </div>
          <div className="min-w-0 text-sm">
            <p>{party.phone || '—'}</p><p className="break-all text-muted-foreground">{party.email}</p>
            {party.kind === 'customer' && (() => {
              const loyalty = customerLoyalty(party.phone, w.inventory.data?.loyalty ?? []);
              return loyalty ? <div className="mt-2 text-xs"><p className="text-muted-foreground">{loyalty.membership}</p><p className="mt-1 font-medium">{loyalty.points} loyalty points · {loyalty.purchases} purchases</p></div> : null;
            })()}
          </div>
          <div className="flex flex-wrap items-center gap-2">
            {canEdit && <Button variant="ghost" className="min-h-11 min-w-11" size="icon" title={`Request edit for ${party.name}`} onClick={() => {
              setId(party.id);
              setDraft({ name: party.name, phone: party.phone, email: party.email, address: party.address, pan_vat_number: party.pan_vat_number, category: catOf(party), is_active: party.is_active });
              setReason(''); setEditRequestKey(''); setOpen(true);
            }}><Pencil/></Button>}
            {party.is_active && canDeactivate && <Button size="sm" className="min-h-11" variant="outline" onClick={() => {
              setDeactivateTarget(deactivateTarget === party.id ? undefined : party.id);
              setDeactivateReason(''); setDeactivateRequestKey('');
            }}>Request deactivation</Button>}
          </div>
          {deactivateTarget === party.id && <div className="mt-2 grid grid-cols-1 gap-2 sm:col-span-3 sm:flex sm:flex-wrap">
            <Input aria-label="Reason for contact deactivation" className="min-h-11 w-full sm:min-w-[220px] sm:flex-1" placeholder="Reason for deactivation" value={deactivateReason} onChange={event => { setDeactivateRequestKey(''); setDeactivateReason(event.target.value); }}/>
            <Button size="sm" className="min-h-11" disabled={deactivateMutation.isPending || deactivateReason.trim().length < 3} onClick={() => deactivateMutation.mutate()}>
              {deactivateMutation.isPending ? 'Submitting…' : 'Submit request'}
            </Button>
            <Button size="sm" className="min-h-11" variant="ghost" onClick={() => setDeactivateTarget(undefined)}>Cancel</Button>
          </div>}
        </article>)}
        {!filtered.length && <p className="py-8 text-sm text-muted-foreground">No matching contacts.</p>}
      </div>}
  </InventoryWorkspace>;
}
