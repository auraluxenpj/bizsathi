import { useState } from 'react';
import { Input } from '@/components/ui/input';
import { addVat, discountPrice, margin, removeVat } from '@/lib/calculators';
import { formatNPR } from '@/lib/format';

const num = (v: string) => (v.trim() === '' || !Number.isFinite(Number(v)) ? null : Number(v));
function Field({ label, value, onChange }: { label: string; value: string; onChange: (v: string) => void }) {
  return <label className="calculator-field block text-sm">{label}<Input aria-label={label} className="mt-1 h-11" type="number" inputMode="decimal" min="0" step="0.01" value={value} onChange={e => onChange(e.target.value)} /></label>;
}
const Out = ({ label, value }: { label: string; value: string }) => <div className="calculator-result-row flex justify-between border-b py-2 text-sm last:border-0"><span className="text-muted-foreground">{label}</span><span className="font-semibold tabular-nums">{value}</span></div>;

export function Calculators() {
  const [amount, setAmount] = useState(''); const [rate, setRate] = useState('13');
  const [price, setPrice] = useState(''); const [pct, setPct] = useState('');
  const [cost, setCost] = useState(''); const [sell, setSell] = useState('');
  const a = num(amount); const r = num(rate) ?? 13; const p = num(price); const d = num(pct); const c = num(cost); const s = num(sell);
  return <main className="calculators-workspace mx-auto max-w-4xl px-4 py-5 md:px-8 md:py-7">
    <header className="calculators-header mb-5">
      <p className="text-xs font-semibold uppercase tracking-wider text-muted-foreground">Business tools</p>
      <h1 className="mt-1 text-2xl font-bold">Calculators</h1>
      <p className="mt-1 text-sm text-muted-foreground">Quick VAT, discount and profit calculations for everyday transactions.</p>
    </header>
    <div className="calculators-grid grid gap-4 lg:grid-cols-2">
      <section className="calculator-card rounded-2xl border bg-card p-5"><div className="calculator-card-heading"><h2 className="font-semibold">VAT calculator</h2><p className="mt-1 text-xs text-muted-foreground">Add VAT or separate VAT from an inclusive amount</p></div>
        <div className="calculator-fields mt-4 grid grid-cols-2 gap-3"><Field label="Amount (NPR)" value={amount} onChange={setAmount} /><Field label="VAT rate %" value={rate} onChange={setRate} /></div>
        {a !== null && <div className="calculator-results mt-4 grid gap-3 sm:grid-cols-2"><div className="calculator-result-group"><p className="text-xs font-semibold uppercase tracking-wide text-muted-foreground">Add VAT</p><Out label="VAT amount" value={formatNPR(addVat(a, r).vat)} /><Out label="Total with VAT" value={formatNPR(addVat(a, r).total)} /></div><div className="calculator-result-group"><p className="text-xs font-semibold uppercase tracking-wide text-muted-foreground">VAT inclusive</p><Out label="Price before VAT" value={formatNPR(removeVat(a, r).base)} /><Out label="VAT amount" value={formatNPR(removeVat(a, r).vat)} /></div></div>}
      </section>
      <section className="calculator-card rounded-2xl border bg-card p-5"><div className="calculator-card-heading"><h2 className="font-semibold">Discount calculator</h2><p className="mt-1 text-xs text-muted-foreground">Calculate savings and final selling price</p></div>
        <div className="calculator-fields mt-4 grid grid-cols-2 gap-3"><Field label="Original price (NPR)" value={price} onChange={setPrice} /><Field label="Discount %" value={pct} onChange={setPct} /></div>
        {p !== null && d !== null && <div className="calculator-results mt-4"><Out label="You save" value={formatNPR(discountPrice(p, d).discount)} /><Out label="Final price" value={formatNPR(discountPrice(p, d).final)} /></div>}
      </section>
      <section className="calculator-card rounded-2xl border bg-card p-5 lg:col-span-2"><div className="calculator-card-heading"><h2 className="font-semibold">Profit & margin calculator</h2><p className="mt-1 text-xs text-muted-foreground">Compare cost and selling price to understand profitability</p></div>
        <div className="calculator-fields mt-4 grid grid-cols-2 gap-3"><Field label="Cost price (NPR)" value={cost} onChange={setCost} /><Field label="Selling price (NPR)" value={sell} onChange={setSell} /></div>
        {c !== null && s !== null && <div className="calculator-results mt-4 grid gap-3 sm:grid-cols-3"><div className="calculator-result-group"><p className="text-xs font-semibold uppercase tracking-wide text-muted-foreground">Profit</p><Out label="Gross profit" value={formatNPR(margin(c, s).profit)} /></div><div className="calculator-result-group"><p className="text-xs font-semibold uppercase tracking-wide text-muted-foreground">Margin</p><Out label="Profit margin" value={`${margin(c, s).marginPct}%`} /></div><div className="calculator-result-group"><p className="text-xs font-semibold uppercase tracking-wide text-muted-foreground">Markup</p><Out label="Markup on cost" value={`${margin(c, s).markupPct}%`} /></div></div>}
      </section>
    </div>
  </main>;
}
