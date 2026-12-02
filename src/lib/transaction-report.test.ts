import { describe, expect, it } from 'vitest';
import { filterTransactions, transactionTotals, type TransactionRow } from './transaction-report';

const row = (type: string, amount: string): TransactionRow => ({
  type,
  amount,
  date: '2026-12-01',
  branchId: 'branch-1',
  party: 'Auraluxe Customer',
  reference: 'INV-001',
  label: type,
});

describe('Transaction Book totals', () => {
  it('separates net sales, net purchases and actual payment movements', () => {
    const totals = transactionTotals([
      row('sale', '100.00'),
      row('sale_return', '12.50'),
      row('purchase', '60.00'),
      row('purchase_return', '10.00'),
      row('payment_in', '45.25'),
      row('payment_out', '22.75'),
    ]);

    expect(totals).toEqual({
      sales: '87.50',
      purchases: '50.00',
      paymentsIn: '45.25',
      paymentsOut: '22.75',
    });
  });

  it('does not mix purchase orders or goods receipts into financial bill totals', () => {
    const totals = transactionTotals([
      row('sale', '100.00'),
      row('purchase', '50.00'),
      row('purchase_order', '900.00'),
      row('goods_receipt', '700.00'),
    ]);

    expect(totals.sales).toBe('100.00');
    expect(totals.purchases).toBe('50.00');
  });
});

describe('Transaction Book filters', () => {
  const rows = [
    row('sale', '100.00'),
    row('sale_return', '10.00'),
    row('purchase', '50.00'),
    row('purchase_return', '5.00'),
    row('payment_in', '90.00'),
    row('payment_out', '40.00'),
  ];

  const filter = (type: 'all' | 'sales' | 'purchases' | 'in' | 'out' | 'returns') =>
    filterTransactions(rows, {
      from: '2026-12-01',
      to: '2026-12-02',
      branch: 'all',
      type,
      search: '',
    });

  it('includes sales returns in the sales view', () => {
    expect(filter('sales').map(r => r.type)).toEqual(['sale', 'sale_return']);
  });

  it('includes purchase returns in the purchases view', () => {
    expect(filter('purchases').map(r => r.type)).toEqual(['purchase', 'purchase_return']);
  });

  it('keeps the dedicated returns view limited to returns', () => {
    expect(filter('returns').map(r => r.type)).toEqual(['sale_return', 'purchase_return']);
  });

  it('finds payments by linked invoice and payment method', () => {
    const payment = {
      ...row('payment_in', '20.00'),
      reference: 'BANK-UTR-77',
      documentReference: 'INV-2026-0042',
      method: 'bank',
    };
    const search = (term: string) =>
      filterTransactions([payment], {
        from: '2026-12-01',
        to: '2026-12-02',
        branch: 'all',
        type: 'all',
        search: term,
      });

    expect(search('INV-2026-0042')).toHaveLength(1);
    expect(search('bank')).toHaveLength(1);
    expect(search('BANK-UTR-77')).toHaveLength(1);
  });
});
