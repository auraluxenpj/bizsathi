import { describe, expect, it } from 'vitest';
import { buildPurchaseStockReconciliation, type PurchaseStockDocument } from './purchase-stock-reconciliation';

const purchase: PurchaseStockDocument = {
  id: 'purchase-1',
  kind: 'purchase',
  status: 'confirmed',
  branch_id: 'branch-1',
  document_date: '2026-12-01',
  reference: 'PINV-001',
  source_id: null,
  lines: [{ variantId: 'variant-1', quantity: '10' }],
};
const receipt: PurchaseStockDocument = {
  id: 'receipt-1',
  kind: 'goods_receipt',
  status: 'confirmed',
  branch_id: 'branch-1',
  document_date: '2026-12-02',
  reference: 'GRN-001',
  source_id: 'purchase-1',
  lines: [{ variantId: 'variant-1', quantity: '6' }],
};
const purchaseReturn: PurchaseStockDocument = {
  id: 'return-1',
  kind: 'purchase_return',
  status: 'confirmed',
  branch_id: 'branch-1',
  document_date: '2026-12-03',
  reference: 'PR-001',
  source_id: 'purchase-1',
  lines: [{ variantId: 'variant-1', quantity: '1' }],
};
const base = {
  variants: [{ id: 'variant-1', name: 'Kurti model A', sku: 'KUR-001' }],
  branches: [{ id: 'branch-1', name: 'Main branch' }],
};

describe('purchase and goods-receipt reconciliation', () => {
  it('shows billed, received, returned and pending quantities separately', () => {
    const result = buildPurchaseStockReconciliation({
      ...base,
      documents: [purchase, receipt, purchaseReturn],
      movements: [
        { id: 'movement-1', document_id: 'receipt-1', branch_id: 'branch-1', variant_id: 'variant-1', quantity: '6' },
        { id: 'movement-2', document_id: 'return-1', branch_id: 'branch-1', variant_id: 'variant-1', quantity: '-1' },
      ],
    });

    expect(result.rows).toEqual([
      expect.objectContaining({
        purchaseReference: 'PINV-001',
        product: 'Kurti model A',
        billed: '10.000',
        received: '6.000',
        returned: '1.000',
        netReceived: '5.000',
        pending: '4.000',
        receiptStatus: 'Partially received',
        movementStatus: 'Matched',
      }),
    ]);
    expect(result.summary).toEqual({
      purchaseInvoices: 1,
      billed: '10.000',
      received: '6.000',
      returned: '1.000',
      pending: '4.000',
      movementIssues: 0,
    });
  });

  it('shows confirmed bills with no goods receipt as not received', () => {
    const result = buildPurchaseStockReconciliation({ ...base, documents: [purchase], movements: [] });
    expect(result.rows[0]).toMatchObject({
      billed: '10.000',
      received: '0.000',
      pending: '10.000',
      receiptStatus: 'Not received',
      movementStatus: 'Not received',
    });
  });

  it('flags a confirmed goods receipt without its linked stock movement', () => {
    const result = buildPurchaseStockReconciliation({ ...base, documents: [purchase, receipt], movements: [] });
    expect(result.findings.map(f => f.code)).toContain('missing_movement');
    expect(result.rows[0]?.movementStatus).toBe('Check required');
  });

  it('flags mismatched, duplicate and orphan stock movements', () => {
    const result = buildPurchaseStockReconciliation({
      ...base,
      documents: [purchase, receipt],
      movements: [
        { id: 'movement-1', document_id: 'receipt-1', branch_id: 'branch-1', variant_id: 'variant-1', quantity: '5' },
        { id: 'movement-2', document_id: 'receipt-1', branch_id: 'branch-1', variant_id: 'variant-1', quantity: '1' },
        { id: 'movement-3', document_id: 'receipt-1', branch_id: 'branch-1', variant_id: 'variant-2', quantity: '2' },
      ],
    });
    expect(result.findings.map(f => f.code)).toEqual(
      expect.arrayContaining(['duplicate_movement', 'orphan_movement']),
    );
    expect(result.findings.some(f => f.code === 'movement_quantity_mismatch')).toBe(false);
    expect(result.rows[0]?.movementStatus).toBe('Check required');
  });

  it('flags stock movement quantity that differs from the receipt quantity', () => {
    const result = buildPurchaseStockReconciliation({
      ...base,
      documents: [purchase, receipt],
      movements: [{ id: 'movement-1', document_id: 'receipt-1', branch_id: 'branch-1', variant_id: 'variant-1', quantity: '5' }],
    });
    expect(result.findings.map(f => f.code)).toContain('movement_quantity_mismatch');
  });


  it('flags received quantities above the supplier bill quantity', () => {
    const overReceipt = { ...receipt, lines: [{ variantId: 'variant-1', quantity: '11' }] };
    const result = buildPurchaseStockReconciliation({
      ...base,
      documents: [purchase, overReceipt],
      movements: [{ id: 'movement-1', document_id: 'receipt-1', branch_id: 'branch-1', variant_id: 'variant-1', quantity: '11' }],
    });
    expect(result.findings.map(f => f.code)).toContain('received_exceeds_billed');
    expect(result.rows[0]?.movementStatus).toBe('Check required');
  });

  it('flags purchase returns above the received quantity', () => {
    const overReturn = { ...purchaseReturn, lines: [{ variantId: 'variant-1', quantity: '7' }] };
    const result = buildPurchaseStockReconciliation({
      ...base,
      documents: [purchase, receipt, overReturn],
      movements: [
        { id: 'movement-1', document_id: 'receipt-1', branch_id: 'branch-1', variant_id: 'variant-1', quantity: '6' },
        { id: 'movement-2', document_id: 'return-1', branch_id: 'branch-1', variant_id: 'variant-1', quantity: '-7' },
      ],
    });
    expect(result.findings.map(f => f.code)).toContain('returned_exceeds_received');
    expect(result.rows[0]?.movementStatus).toBe('Check required');
  });

  it('ignores draft purchase and receipt documents', () => {
    const result = buildPurchaseStockReconciliation({
      ...base,
      documents: [purchase, { ...receipt, status: 'draft' }, { ...purchase, id: 'draft-purchase', status: 'draft' }],
      movements: [],
    });
    expect(result.rows).toHaveLength(1);
    expect(result.rows[0]?.received).toBe('0.000');
  });
});
