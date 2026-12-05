import { useEffect, useState } from 'react';
import { useServerFn } from '@tanstack/react-start';
import { CheckCircle2, ChevronDown, ChevronUp, RefreshCw } from 'lucide-react';
import { Button } from '@/components/ui/button';
import { Input } from '@/components/ui/input';
import { acceptWebsiteInventoryReturn, listWebsiteInventoryReturnCandidates } from '@/lib/website-inventory-returns.functions';
import { AURALUXE_BUSINESS_ID } from '@/lib/website-sync';

type Candidate = {
  reservationId: string;
  branchId: string;
  reference: string;
  finalizationReference: string | null;
  committedAt: string;
  items: { sku: string; soldQuantity: number; returnedQuantity: number; remainingQuantity: number }[];
};
type Props = { businessId: string; branchId: string };

export function WebsiteInventoryReturns({ businessId, branchId }: Props) {
  const list = useServerFn(listWebsiteInventoryReturnCandidates);
  const accept = useServerFn(acceptWebsiteInventoryReturn);
  const [rows, setRows] = useState<Candidate[]>([]);
  const [selected, setSelected] = useState<Candidate | null>(null);
  const [quantities, setQuantities] = useState<Record<string, { quantity: string; restockQuantity: string }>>({});
  const [reference, setReference] = useState('');
  const [returnId, setReturnId] = useState('');
  const [loading, setLoading] = useState(false);
  const [saving, setSaving] = useState(false);
  const [loaded, setLoaded] = useState(false);
  const [error, setError] = useState('');
  const [message, setMessage] = useState('');
  const [submissionUncertain, setSubmissionUncertain] = useState(false);

  useEffect(() => {
    setRows([]); setSelected(null); setQuantities({}); setReference(''); setReturnId(''); setLoaded(false); setError(''); setMessage(''); setSubmissionUncertain(false);
  }, [businessId, branchId]);

  async function refresh() {
    if (businessId !== AURALUXE_BUSINESS_ID || !branchId || loading) return;
    setLoading(true); setError(''); setMessage('');
    try {
      const result = await list({ data: { businessId: AURALUXE_BUSINESS_ID, branchId } });
      setRows(result as Candidate[]);
      setLoaded(true);
      if (selected && !result.some((item: Candidate) => item.reservationId === selected.reservationId)) setSelected(null);
    } catch (e) {
      setError(e instanceof Error ? e.message : 'Website return list could not be loaded.');
    } finally { setLoading(false); }
  }

  function openReturn(candidate: Candidate) {
    setSelected(candidate);
    setReturnId(crypto.randomUUID());
    setReference(`Website return ${candidate.finalizationReference || candidate.reference}`.slice(0, 160));
    setQuantities(Object.fromEntries(candidate.items.map(item => [item.sku, { quantity: '', restockQuantity: '0' }])));
    setError(''); setMessage(''); setSubmissionUncertain(false);
  }

  async function submitReturn() {
    if (!selected || saving || !returnId || !reference.trim()) return;
    const items = selected.items.map(item => ({
      sku: item.sku,
      quantity: Number(quantities[item.sku]?.quantity || 0),
      restockQuantity: Number(quantities[item.sku]?.restockQuantity || 0),
    })).filter(item => item.quantity > 0);
    if (!items.length || items.some(item => !Number.isInteger(item.quantity) || !Number.isInteger(item.restockQuantity) || item.quantity > (selected.items.find(line => line.sku === item.sku)?.remainingQuantity ?? 0) || item.restockQuantity > item.quantity)) {
      setError('Enter a valid received quantity for at least one SKU. Restock quantity cannot exceed the quantity physically received.');
      return;
    }
    if (!window.confirm('Confirm that these items have physically arrived at the selected Nepalgunj fulfilment branch. Only the Restock quantity will be added to available stock; the balance is recorded as non-restockable.')) return;
    setSaving(true); setError(''); setMessage('');
    try {
      await accept({ data: {
        businessId: AURALUXE_BUSINESS_ID,
        branchId,
        returnId,
        reservationId: selected.reservationId,
        reference: reference.trim(),
        items,
      } });
      const refreshed = await list({ data: { businessId: AURALUXE_BUSINESS_ID, branchId } });
      setRows(refreshed as Candidate[]);
      setLoaded(true);
      setMessage('Return accepted. The inventory ledger has recorded the sellable quantity once.');
      setSubmissionUncertain(false);
      setSelected(null);
    } catch (e) {
      setSubmissionUncertain(true);
      setError(e instanceof Error ? e.message : 'Return acceptance failed. If the result is uncertain, retry with the same return draft and do not change its quantities or reference.');
    } finally { setSaving(false); }
  }

  if (businessId !== AURALUXE_BUSINESS_ID) return null;

  return <div className="website-inventory-returns mt-8 border-t pt-5">
    <div className="website-returns-heading flex flex-wrap items-center justify-between gap-3">
      <div><h3 className="text-lg font-semibold">Website returns</h3><p className="mt-1 text-sm text-muted-foreground">Review committed website sales and record returns only after physical receipt.</p></div>
      <Button type="button" variant="outline" disabled={!branchId || loading || saving} onClick={refresh}><RefreshCw className={loading ? 'animate-spin' : ''} />{loading ? 'Loading…' : 'Refresh returns'}</Button>
    </div>
    {!branchId && <p className="mt-4 text-sm text-muted-foreground">Select the Nepalgunj fulfilment branch above to review returns.</p>}
    {error && <p role="alert" className="mt-4 text-sm text-destructive">{error}</p>}
    {message && <p role="status" className="mt-4 text-sm text-green-700"><CheckCircle2 className="mr-1 inline h-4 w-4" />{message}</p>}
    {loaded && !rows.length && <p className="mt-4 rounded-md border p-4 text-sm text-muted-foreground">No committed website sales have quantities awaiting return.</p>}
    {rows.length > 0 && <div className="website-return-editor mt-4 space-y-3">{rows.map(candidate => <div key={candidate.reservationId} className="website-return-card rounded-md border p-3">
      <div className="flex flex-wrap items-start justify-between gap-3">
        <div><p className="font-medium">{candidate.finalizationReference || candidate.reference}</p><p className="mt-1 text-xs text-muted-foreground">Committed {new Date(candidate.committedAt).toLocaleString()} · {candidate.items.length} SKU lines</p></div>
        <Button type="button" size="sm" variant="outline" disabled={saving || loading} onClick={() => selected?.reservationId === candidate.reservationId ? setSelected(null) : openReturn(candidate)}>{selected?.reservationId === candidate.reservationId ? <><ChevronUp />Close</> : <><ChevronDown />Receive return</>}</Button>
      </div>
      {selected?.reservationId === candidate.reservationId && <div className="mt-4 space-y-3">
        <label className="block text-sm">Return reference<Input value={reference} maxLength={160} onChange={e => setReference(e.target.value)} className="mt-1" disabled={submissionUncertain} /></label>
        <div className="website-return-table overflow-x-auto"><table className="w-full min-w-[620px] text-left text-sm"><thead><tr className="border-b text-muted-foreground"><th className="py-2 pr-3">SKU</th><th className="py-2 pr-3">Sold</th><th className="py-2 pr-3">Already returned</th><th className="py-2 pr-3">Remaining</th><th className="py-2 pr-3">Received now</th><th className="py-2">Restock</th></tr></thead><tbody>{candidate.items.map(item => <tr key={item.sku} className="border-b last:border-0"><td className="py-2 pr-3 font-medium">{item.sku}</td><td className="pr-3 tabular-nums">{item.soldQuantity}</td><td className="pr-3 tabular-nums">{item.returnedQuantity}</td><td className="pr-3 tabular-nums">{item.remainingQuantity}</td><td className="pr-3"><Input type="number" min="0" max={item.remainingQuantity} step="1" value={quantities[item.sku]?.quantity ?? ''} onChange={e => setQuantities(prev => ({ ...prev, [item.sku]: { quantity: e.target.value, restockQuantity: prev[item.sku]?.restockQuantity ?? '0' } }))} className="w-24" disabled={submissionUncertain} aria-label={`Received quantity for ${item.sku}`} /></td><td><Input type="number" min="0" max={Number(quantities[item.sku]?.quantity || 0)} step="1" value={quantities[item.sku]?.restockQuantity ?? '0'} onChange={e => setQuantities(prev => ({ ...prev, [item.sku]: { quantity: prev[item.sku]?.quantity ?? '', restockQuantity: e.target.value } }))} className="w-24" disabled={submissionUncertain} aria-label={`Restock quantity for ${item.sku}`} /></td></tr>)}</tbody></table></div>
        <p className="text-xs text-muted-foreground">Restock only inspected, sellable units. Damaged, incomplete or otherwise unsellable units are recorded as received but do not increase stock. This action does not issue a customer refund or accounting voucher.</p>
        <div className="website-return-submit flex justify-end"><Button type="button" disabled={saving || !reference.trim()} onClick={submitReturn}>{saving ? 'Accepting…' : submissionUncertain ? 'Retry same return' : 'Accept physical return'}</Button></div>
        <p className="text-xs text-muted-foreground">If the response is interrupted, keep this draft unchanged and retry with the same reference and quantities.</p>
      </div>}
    </div>)}</div>}
  </div>;
}
