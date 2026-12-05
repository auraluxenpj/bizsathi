import { useMemo } from 'react';
import {
  buildPurchaseStockReconciliation,
  type PurchaseStockBranch,
  type PurchaseStockDocument,
  type PurchaseStockMovement,
  type PurchaseStockVariant,
} from '@/lib/purchase-stock-reconciliation';

const quantity = (value: string) =>
  Number(value).toLocaleString('en-NP', { minimumFractionDigits: 3, maximumFractionDigits: 3 });

function Summary({ label, value, warning = false }: { label: string; value: string | number; warning?: boolean }) {
  return (
    <article className="rounded-xl border bg-card p-4">
      <p className="text-xs font-medium text-muted-foreground">{label}</p>
      <p className={`mt-2 text-xl font-semibold tabular-nums ${warning ? 'text-amber-600' : ''}`}>{value}</p>
    </article>
  );
}

export function PurchaseStockReconciliation({
  documents,
  movements,
  variants,
  branches,
}: {
  documents: PurchaseStockDocument[];
  movements: PurchaseStockMovement[];
  variants: PurchaseStockVariant[];
  branches: PurchaseStockBranch[];
}) {
  const result = useMemo(
    () => buildPurchaseStockReconciliation({ documents, movements, variants, branches }),
    [documents, movements, variants, branches],
  );

  return (
    <section className="purchase-stock-reconciliation py-6">
      <header className="purchase-stock-heading mb-5">
        <h2 className="brand text-xl">Purchase & stock reconciliation</h2>
        <p className="mt-2 max-w-3xl text-sm leading-6 text-muted-foreground">
          A purchase invoice records what the supplier billed; it does not add stock. A confirmed goods receipt adds stock, and a purchase return removes it. Pending quantity is billed minus received.
        </p>
        <p className="mt-2 text-xs text-muted-foreground">
          Read-only audit · No invoices, payments or stock quantities are changed.
        </p>
      </header>

      <div className="purchase-stock-summary grid gap-3 sm:grid-cols-2 xl:grid-cols-5">
        <Summary label="Purchase invoices" value={result.summary.purchaseInvoices} />
        <Summary label="Billed quantity" value={quantity(result.summary.billed)} />
        <Summary label="Received quantity" value={quantity(result.summary.received)} />
        <Summary label="Pending to receive" value={quantity(result.summary.pending)} />
        <Summary label="Reconciliation issues" value={result.summary.movementIssues} warning={result.summary.movementIssues > 0} />
      </div>

      {result.findings.length > 0 && (
        <section className="purchase-stock-findings mt-5 rounded-xl border border-amber-500/40 bg-amber-500/5 p-4">
          <h3 className="text-sm font-semibold">Receiving / stock checks need review</h3>
          <ul className="mt-3 space-y-2">
            {result.findings.slice(0, 20).map((finding, index) => (
              <li key={`${finding.code}:${finding.documentReference}:${finding.variantId}:${index}`} className="text-xs leading-5">
                <span className="font-semibold">{finding.documentReference}</span>
                {' · '}{finding.message}
                {finding.expected !== undefined && finding.actual !== undefined && (
                  <span className="text-muted-foreground"> Expected {finding.expected}; recorded {finding.actual}.</span>
                )}
              </li>
            ))}
          </ul>
          {result.findings.length > 20 && (
            <p className="mt-3 text-xs text-muted-foreground">Showing the first 20 of {result.findings.length} findings.</p>
          )}
        </section>
      )}

      <div className="purchase-stock-table mt-5 overflow-x-auto rounded-xl border bg-card">
        <table className="w-full min-w-[980px] text-left text-sm">
          <thead className="bg-muted/50 text-xs text-muted-foreground">
            <tr>
              <th className="px-3 py-3 font-medium">Purchase invoice / branch</th>
              <th className="px-3 py-3 font-medium">Product / SKU</th>
              <th className="px-3 py-3 text-right font-medium">Billed</th>
              <th className="px-3 py-3 text-right font-medium">Received</th>
              <th className="px-3 py-3 text-right font-medium">Returned</th>
              <th className="px-3 py-3 text-right font-medium">Pending</th>
              <th className="px-3 py-3 font-medium">Receipt status</th>
              <th className="px-3 py-3 font-medium">Stock movement</th>
            </tr>
          </thead>
          <tbody className="divide-y">
            {result.rows.map((row, index) => (
              <tr key={`${row.purchaseId}:${row.variantId}:${index}`}>
                <td className="px-3 py-3 align-top">
                  <span className="block font-semibold">{row.purchaseReference}</span>
                  <span className="mt-1 block text-xs text-muted-foreground">{row.date} · {row.branch}</span>
                </td>
                <td className="px-3 py-3 align-top">
                  <span className="block font-medium">{row.product}</span>
                  <span className="mt-1 block text-xs text-muted-foreground">{row.sku || 'No SKU'}</span>
                </td>
                <td className="px-3 py-3 text-right tabular-nums">{quantity(row.billed)}</td>
                <td className="px-3 py-3 text-right tabular-nums">{quantity(row.received)}</td>
                <td className="px-3 py-3 text-right tabular-nums">{quantity(row.returned)}</td>
                <td className="px-3 py-3 text-right font-semibold tabular-nums">{quantity(row.pending)}</td>
                <td className="px-3 py-3 text-xs">{row.receiptStatus}</td>
                <td className="px-3 py-3 text-xs">
                  <span className={row.movementStatus === 'Matched' ? 'font-medium text-emerald-600' : row.movementStatus === 'Check required' ? 'font-medium text-destructive' : 'text-muted-foreground'}>
                    {row.movementStatus}
                  </span>
                </td>
              </tr>
            ))}
            {!result.rows.length && (
              <tr><td colSpan={8} className="px-4 py-14 text-center text-sm text-muted-foreground">No confirmed purchase invoices found for this business.</td></tr>
            )}
          </tbody>
        </table>
      </div>
      <p className="mt-3 text-xs text-muted-foreground">
        Returned quantity is shown separately. Net received is {quantity(result.summary.received)} received minus {quantity(result.summary.returned)} returned; it is not the same as pending to receive.
      </p>
    </section>
  );
}
