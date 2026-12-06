import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { RouterProvider, createMemoryHistory, createRootRoute, createRouter } from '@tanstack/react-router';
import { render, screen } from '@testing-library/react';
import { beforeEach, describe, expect, it, vi } from 'vitest';

const inventoryData = vi.hoisted(() => ({
  variants: [] as Array<{ id: string; sku: string; is_active: boolean; reorder_level: number; unit: string; products: { name: string; is_active: boolean } }>,
  movements: [] as Array<{ variant_id: string; branch_id: string; quantity: number }>,
}));

vi.mock('@tanstack/react-start', () => ({ useServerFn: (fn: unknown) => fn }));
vi.mock('@/lib/inventory.functions', () => ({
  getInventory: async () => ({ variants: inventoryData.variants, movements: inventoryData.movements }),
}));

import { LowStockSummary } from '@/components/low-stock-summary';

function mount() {
  const root = createRootRoute({ component: () => <LowStockSummary businessId="business-1" branches={[{ id: 'branch-1', name: 'Main branch' }]} branchId="" /> });
  const router = createRouter({ routeTree: root, history: createMemoryHistory({ initialEntries: ['/'] }) });
  return render(<QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}><RouterProvider router={router} /></QueryClientProvider>);
}

function makeVariants(count: number) {
  return Array.from({ length: count }, (_, index) => ({
    id: `variant-${index + 1}`,
    sku: `SKU-${index + 1}`,
    is_active: true,
    reorder_level: 5,
    unit: 'pcs',
    products: { name: `Product ${index + 1}`, is_active: true },
  }));
}

beforeEach(() => {
  inventoryData.variants = makeVariants(7);
  inventoryData.movements = [];
});

describe('Low stock summary preview', () => {
  it('states when only five of the total low-stock items are shown', async () => {
    mount();

    expect(await screen.findByRole('status')).toHaveTextContent('Showing 5 of 7 low-stock items.');
    expect(screen.getByText('Product 1 · SKU-1')).toBeInTheDocument();
    expect(screen.getByText('Product 5 · SKU-5')).toBeInTheDocument();
    expect(screen.queryByText('Product 6 · SKU-6')).not.toBeInTheDocument();
    expect(screen.getByRole('link', { name: 'View inventory' })).toHaveAttribute('href', '/inventory');
  });

  it('does not show a shortened-preview notice when all items fit', async () => {
    inventoryData.variants = makeVariants(3);
    mount();

    expect(await screen.findByText('Product 3 · SKU-3')).toBeInTheDocument();
    expect(screen.queryByRole('status')).not.toBeInTheDocument();
  });
});
