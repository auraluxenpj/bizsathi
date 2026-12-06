import { fireEvent, render, screen, within } from '@testing-library/react';
import { describe, expect, it, vi } from 'vitest';

const fixture = vi.hoisted(() => ({
  businessId: '55555555-5555-4555-8555-555555555555',
  businesses: [{ id: '55555555-5555-4555-8555-555555555555', name: 'Auraluxe', role: 'owner' }],
  manager: true,
  canApproveCounts: true,
  canPost: true,
  access: {
    data: {
      userId: '66666666-6666-4666-8666-666666666666',
      branches: [
        { id: '33333333-3333-4333-8333-333333333333', name: 'Main Branch', is_active: true },
        { id: '77777777-7777-4777-8777-777777777777', name: 'Outlet Branch', is_active: true },
      ],
    },
    isPending: false,
    error: null,
    refetch: vi.fn(),
  },
  inventory: {
    data: {
      variants: [
        { id: '11111111-1111-4111-8111-111111111111', name: 'Red / M', sku: 'AUR-RED-M', unit: 'pcs', is_active: true, products: { name: 'Party Kurti', is_active: true } },
        { id: '22222222-2222-4222-8222-222222222222', name: 'Blue / L', sku: 'AUR-BLU-L', unit: 'pcs', is_active: true, products: { name: 'Festive Dress', is_active: true } },
      ],
      movements: [
        { id: 'm1', variant_id: '11111111-1111-4111-8111-111111111111', branch_id: '33333333-3333-4333-8333-333333333333', quantity: 4.5 },
        { id: 'm2', variant_id: '22222222-2222-4222-8222-222222222222', branch_id: '77777777-7777-4777-8777-777777777777', quantity: 2 },
      ],
      canViewPurchasePrice: false,
    },
    isPending: false,
    error: null,
    refetch: vi.fn(),
  },
}));

vi.mock('@tanstack/react-router', () => ({ useSearch: () => ({ tool: 'on-hand' }) }));
vi.mock('@tanstack/react-query', async (importOriginal) => ({
  ...(await importOriginal<typeof import('@tanstack/react-query')>()),
  useMutation: () => ({ mutate: vi.fn(), isPending: false }),
}));
vi.mock('@tanstack/react-start', () => ({ useServerFn: (fn: unknown) => fn }));
vi.mock('./inventory-workspace', () => ({
  useInventoryWorkspace: () => fixture,
  InventoryWorkspace: ({ children }: { children: import('react').ReactNode }) => <>{children}</>,
}));
vi.mock('./commerce-workspace', () => ({ useCommerce: () => ({ commerce: { isPending: false, error: null, data: null } }) }));
vi.mock('@/lib/inventory.functions', () => ({ postStock: vi.fn() }));
vi.mock('./website-stock-sync', () => ({ WebsiteStockSync: () => null }));
vi.mock('./stock-correction', () => ({ StockCorrection: () => null }));
vi.mock('./physical-count-reconciliation', () => ({ PhysicalCountReconciliation: () => null }));
vi.mock('./manual-inventory-count-sheet', () => ({ ManualInventoryCountSheet: () => null }));
vi.mock('./purchase-stock-reconciliation', () => ({ PurchaseStockReconciliation: () => null }));

import { StockLedger } from './stock-ledger';

describe('mobile Stock on Hand', () => {
  it('shows mobile cards and preserves the desktop table with existing quantities', () => {
    render(<StockLedger />);

    const cards = screen.getByTestId('stock-on-hand-mobile-cards');
    expect(within(cards).getAllByText('Party Kurti').length).toBeGreaterThan(0);
    expect(within(cards).getAllByText('Red / M').length).toBeGreaterThan(0);
    expect(within(cards).getAllByText('SKU: AUR-RED-M').length).toBeGreaterThan(0);
    expect(within(cards).getAllByText('Main Branch').length).toBeGreaterThan(0);
    expect(within(cards).getByText(/4\.5/)).toBeInTheDocument();
    expect(within(cards).getAllByText('pcs').length).toBeGreaterThan(0);

    expect(document.querySelector('.stock-on-hand-table')).toBeInTheDocument();
    expect(screen.getByRole('table')).toBeInTheDocument();
  });

  it('filters mobile stock cards using only the existing authorized branch list', () => {
    render(<StockLedger />);

    fireEvent.change(screen.getByLabelText('Stock branch filter'), {
      target: { value: '77777777-7777-4777-8777-777777777777' },
    });

    const cards = screen.getByTestId('stock-on-hand-mobile-cards');
    expect(within(cards).getAllByText('Festive Dress').length).toBeGreaterThan(0);
    expect(within(cards).getAllByText('Outlet Branch').length).toBeGreaterThan(0);
    expect(within(cards).getAllByText('Party Kurti').length).toBeGreaterThan(0);
    expect(within(cards).getByText('Festive Dress')).toBeInTheDocument();
    expect(within(cards).getAllByText('0').length).toBeGreaterThan(0);
    expect(within(cards).queryByText('Main Branch')).not.toBeInTheDocument();
  });
});
