import Decimal from 'decimal.js';

export type TransactionFilter = 'all' | 'sales' | 'purchases' | 'in' | 'out' | 'returns';
export type TransactionRow = {
  type: string;
  date: string;
  branchId: string;
  party: string;
  reference: string;
  label: string;
  amount: string;
  method?: string;
  documentReference?: string;
};

export function filterTransactions<T extends TransactionRow>(
  rows: T[],
  f: { from: string; to: string; branch: string; type: TransactionFilter; search: string },
) {
  const q = f.search.trim().toLowerCase();
  return rows.filter(
    r =>
      r.date >= f.from &&
      r.date <= f.to &&
      (f.branch === 'all' || r.branchId === f.branch) &&
      (f.type === 'all' ||
        (f.type === 'sales' && (r.type === 'sale' || r.type === 'sale_return')) ||
        (f.type === 'purchases' && (r.type === 'purchase' || r.type === 'purchase_return')) ||
        (f.type === 'in' && r.type === 'payment_in') ||
        (f.type === 'out' && r.type === 'payment_out') ||
        (f.type === 'returns' && r.type.endsWith('_return'))) &&
      `${r.party} ${r.reference} ${r.documentReference ?? ''} ${r.method ?? ''} ${r.label}`.toLowerCase().includes(q),
  );
}

/** Financial document totals exclude non-posting workflow records such as purchase orders and goods receipts. */
export function transactionTotals(rows: TransactionRow[]) {
  const sum = (types: string[], negativeTypes: string[] = []) =>
    rows
      .filter(r => types.includes(r.type))
      .reduce(
        (total, row) =>
          total.plus(new Decimal(row.amount).times(negativeTypes.includes(row.type) ? -1 : 1)),
        new Decimal(0),
      )
      .toFixed(2);

  return {
    sales: sum(['sale', 'sale_return'], ['sale_return']),
    purchases: sum(['purchase', 'purchase_return'], ['purchase_return']),
    paymentsIn: sum(['payment_in']),
    paymentsOut: sum(['payment_out']),
  };
}
