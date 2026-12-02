import Decimal from 'decimal.js';

export type PurchaseStockDocument = {
  id: string;
  kind: string;
  status: string;
  branch_id: string;
  document_date: string;
  reference: string;
  source_id?: string | null;
  lines: unknown;
};

export type PurchaseStockMovement = {
  id: string;
  branch_id: string;
  variant_id: string;
  quantity: string | number;
  document_id?: string | null;
};

export type PurchaseStockVariant = { id: string; name: string; sku: string };
export type PurchaseStockBranch = { id: string; name: string };

export type PurchaseStockFinding = {
  code: 'missing_movement' | 'duplicate_movement' | 'movement_quantity_mismatch' | 'orphan_movement' | 'received_exceeds_billed' | 'returned_exceeds_received';
  purchaseReference: string;
  documentReference: string;
  variantId: string;
  message: string;
  expected?: string;
  actual?: string;
};

export type PurchaseStockRow = {
  purchaseId: string;
  purchaseReference: string;
  date: string;
  branch: string;
  variantId: string;
  product: string;
  sku: string;
  billed: string;
  received: string;
  returned: string;
  netReceived: string;
  pending: string;
  receiptStatus: 'Not received' | 'Partially received' | 'Fully received';
  movementStatus: 'Not received' | 'Matched' | 'Check required';
};

type PurchaseLine = { variantId: string; quantity: Decimal };

function readLines(value: unknown): PurchaseLine[] {
  if (!Array.isArray(value)) return [];
  return value.flatMap((line): PurchaseLine[] => {
    if (!line || typeof line !== 'object') return [];
    const row = line as { variantId?: unknown; quantity?: unknown };
    if (typeof row.variantId !== 'string' || !row.variantId) return [];
    try {
      const quantity = new Decimal(row.quantity as Decimal.Value);
      return quantity.isFinite() && quantity.gt(0) ? [{ variantId: row.variantId, quantity }] : [];
    } catch {
      return [];
    }
  });
}

const qty = (value: Decimal) => value.toFixed(3);
const scopeKey = (branchId: string, variantId: string) => `${branchId}:${variantId}`;

/**
 * Read-only reconciliation of confirmed supplier bills, linked goods receipts,
 * purchase returns and the stock movements created by those receipts/returns.
 * Purchase bills themselves do not move stock.
 */
export function buildPurchaseStockReconciliation(input: {
  documents: PurchaseStockDocument[];
  movements: PurchaseStockMovement[];
  variants: PurchaseStockVariant[];
  branches: PurchaseStockBranch[];
}) {
  const purchases = input.documents.filter(d => d.kind === 'purchase' && d.status === 'confirmed');
  const receipts = input.documents.filter(d => d.kind === 'goods_receipt' && d.status === 'confirmed');
  const returns = input.documents.filter(d => d.kind === 'purchase_return' && d.status === 'confirmed');
  const receiptByPurchase = new Map<string, PurchaseStockDocument[]>();
  const returnByPurchase = new Map<string, PurchaseStockDocument[]>();
  for (const receipt of receipts) {
    if (!receipt.source_id) continue;
    receiptByPurchase.set(receipt.source_id, [...(receiptByPurchase.get(receipt.source_id) ?? []), receipt]);
  }
  for (const returned of returns) {
    if (!returned.source_id) continue;
    returnByPurchase.set(returned.source_id, [...(returnByPurchase.get(returned.source_id) ?? []), returned]);
  }

  const findings: PurchaseStockFinding[] = [];
  const checkDocumentMovements = (purchase: PurchaseStockDocument, stockDoc: PurchaseStockDocument) => {
    const lines = readLines(stockDoc.lines);
    const expectedByVariant = new Map<string, Decimal>();
    for (const line of lines) {
      expectedByVariant.set(line.variantId, (expectedByVariant.get(line.variantId) ?? new Decimal(0)).plus(line.quantity));
    }
    const actualRows = input.movements.filter(m => m.document_id === stockDoc.id && m.branch_id === stockDoc.branch_id);
    const seen = new Set<string>();
    for (const [variantId, quantity] of expectedByVariant) {
      const matching = actualRows.filter(m => m.variant_id === variantId);
      const expected = stockDoc.kind === 'goods_receipt' ? quantity : quantity.negated();
      const actual = matching.reduce((sum, movement) => sum.plus(movement.quantity), new Decimal(0));
      if (!matching.length) {
        findings.push({
          code: 'missing_movement',
          purchaseReference: purchase.reference,
          documentReference: stockDoc.reference,
          variantId,
          expected: qty(expected),
          actual: '0.000',
          message: 'Confirmed receipt/return has no linked stock movement.',
        });
      } else {
        seen.add(variantId);
        if (matching.length > 1) {
          findings.push({
            code: 'duplicate_movement',
            purchaseReference: purchase.reference,
            documentReference: stockDoc.reference,
            variantId,
            expected: qty(expected),
            actual: qty(actual),
            message: 'More than one stock movement exists for this document and variant.',
          });
        }
        if (!actual.eq(expected)) {
          findings.push({
            code: 'movement_quantity_mismatch',
            purchaseReference: purchase.reference,
            documentReference: stockDoc.reference,
            variantId,
            expected: qty(expected),
            actual: qty(actual),
            message: 'Stock movement quantity does not match the confirmed receipt/return line.',
          });
        }
      }
    }
    for (const movement of actualRows) {
      if (!expectedByVariant.has(movement.variant_id) || !seen.has(movement.variant_id)) {
        if (!expectedByVariant.has(movement.variant_id)) {
          findings.push({
            code: 'orphan_movement',
            purchaseReference: purchase.reference,
            documentReference: stockDoc.reference,
            variantId: movement.variant_id,
            expected: '0.000',
            actual: qty(new Decimal(movement.quantity)),
            message: 'Stock movement references a variant not present on the confirmed receipt/return.',
          });
        }
      }
    }
  };

  for (const purchase of purchases) {
    for (const doc of [...(receiptByPurchase.get(purchase.id) ?? []), ...(returnByPurchase.get(purchase.id) ?? [])]) {
      checkDocumentMovements(purchase, doc);
    }
  }

  const rows: PurchaseStockRow[] = [];
  for (const purchase of purchases) {
    const branch = input.branches.find(b => b.id === purchase.branch_id)?.name ?? purchase.branch_id;
    const receivedDocs = receiptByPurchase.get(purchase.id) ?? [];
    const returnedDocs = returnByPurchase.get(purchase.id) ?? [];
    const receivedByVariant = new Map<string, Decimal>();
    const returnedByVariant = new Map<string, Decimal>();
    for (const doc of receivedDocs) {
      for (const line of readLines(doc.lines)) {
        receivedByVariant.set(line.variantId, (receivedByVariant.get(line.variantId) ?? new Decimal(0)).plus(line.quantity));
      }
    }
    for (const doc of returnedDocs) {
      for (const line of readLines(doc.lines)) {
        returnedByVariant.set(line.variantId, (returnedByVariant.get(line.variantId) ?? new Decimal(0)).plus(line.quantity));
      }
    }

    for (const line of readLines(purchase.lines)) {
      const received = receivedByVariant.get(line.variantId) ?? new Decimal(0);
      const returned = returnedByVariant.get(line.variantId) ?? new Decimal(0);
      const pending = line.quantity.minus(received);
      const netReceived = received.minus(returned);
      if (received.gt(line.quantity)) {
        findings.push({
          code: 'received_exceeds_billed',
          purchaseReference: purchase.reference,
          documentReference: purchase.reference,
          variantId: line.variantId,
          expected: qty(line.quantity),
          actual: qty(received),
          message: 'Received quantity exceeds the confirmed supplier bill quantity.',
        });
      }
      if (returned.gt(received)) {
        findings.push({
          code: 'returned_exceeds_received',
          purchaseReference: purchase.reference,
          documentReference: purchase.reference,
          variantId: line.variantId,
          expected: qty(received),
          actual: qty(returned),
          message: 'Returned quantity exceeds the quantity received from this supplier bill.',
        });
      }
      const lineFindings = findings.filter(f => f.purchaseReference === purchase.reference && f.variantId === line.variantId);
      const receiptStatus = received.isZero() ? 'Not received' : pending.gt(0) ? 'Partially received' : 'Fully received';
      const hasStockDocs = receivedDocs.some(d => readLines(d.lines).some(l => l.variantId === line.variantId)) ||
        returnedDocs.some(d => readLines(d.lines).some(l => l.variantId === line.variantId));
      const movementStatus = !hasStockDocs ? 'Not received' : lineFindings.length ? 'Check required' : 'Matched';
      const variant = input.variants.find(v => v.id === line.variantId);
      rows.push({
        purchaseId: purchase.id,
        purchaseReference: purchase.reference,
        date: purchase.document_date,
        branch,
        variantId: line.variantId,
        product: variant?.name ?? line.variantId,
        sku: variant?.sku ?? '',
        billed: qty(line.quantity),
        received: qty(received),
        returned: qty(returned),
        netReceived: qty(netReceived),
        pending: qty(pending),
        receiptStatus,
        movementStatus,
      });
    }
  }

  rows.sort((a, b) => b.date.localeCompare(a.date) || a.purchaseReference.localeCompare(b.purchaseReference) || a.product.localeCompare(b.product));
  return {
    rows,
    findings,
    summary: {
      purchaseInvoices: new Set(rows.map(r => r.purchaseId)).size,
      billed: qty(rows.reduce((sum, row) => sum.plus(row.billed), new Decimal(0))),
      received: qty(rows.reduce((sum, row) => sum.plus(row.received), new Decimal(0))),
      returned: qty(rows.reduce((sum, row) => sum.plus(row.returned), new Decimal(0))),
      pending: qty(rows.reduce((sum, row) => sum.plus(row.pending), new Decimal(0))),
      movementIssues: findings.length,
    },
  };
}
