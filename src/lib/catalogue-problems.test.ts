import { describe, it, expect } from 'vitest';
import { catalogueProblems, makeSkusUnique, parseCatalogueCsv, resolveCataloguePreviewMatches } from './inventory-csv';
const row = (product_name: string, variant_name: string, sku: string, barcode = '') => ({ product_name, variant_name, sku, barcode });
// The shape of the sheet that failed to import: every size of a product shares one SKU.
const sheet = ['M', 'L', 'XL', '2XL', '3XL'].map((v) => row('ANUSHREE01', v, 'AL-KURTI-001')).concat(['M', 'L'].map((v) => row('ANUSHREE03', v, 'AL-KURTI-003')));
describe('Catalogue import problems', () => {
  it('flags a SKU repeated across sizes, with its row count', () => {
    const p = catalogueProblems(sheet);
    expect(p.any).toBe(true); expect(p.duplicateSkus).toEqual([{ sku: 'AL-KURTI-001', count: 5 }, { sku: 'AL-KURTI-003', count: 2 }]);
  });
  it('allows existing SKUs so matching variants can be updated', () => {
    const p = catalogueProblems([row('A', 'M', 'AL-1'), row('B', 'M', 'AL-2')]);
    expect(p.any).toBe(false);
  });
  it('flags repeated barcodes but ignores blank ones', () => {
    const p = catalogueProblems([row('A', 'M', 'S1', '123'), row('A', 'L', 'S2', '123'), row('B', 'M', 'S3'), row('B', 'L', 'S4')]);
    expect(p.duplicateBarcodes).toEqual(['123']);
  });
  it('reports no problems for a clean sheet', () => expect(catalogueProblems([row('A', 'M', 'S1'), row('A', 'L', 'S2')]).any).toBe(false));
});
describe('Catalogue preview identity matching', () => {
  const existing = [
    { id: 'v1', sku: 'AL-1', model_code: 'M1', barcode: '123 456' },
    { id: 'v2', sku: 'AL-2', model_code: 'M2', barcode: '234567' },
    { id: 'v3', sku: 'AL-3', model_code: 'M2', barcode: '234567' },
    { id: 'v4', sku: 'AL-4', model_code: 'M4', barcode: '456789' },
  ];
  it('prefers exact SKU and falls back to a unique model-code and barcode pair', () => {
    const matches = resolveCataloguePreviewMatches([
      { sku: ' al-1 ', model_code: 'WRONG', barcode: '999' },
      { sku: 'NEW-SKU', model_code: 'm4', barcode: '456 789' },
    ], existing);
    expect(matches.map(item => item?.id ?? null)).toEqual(['v1', 'v4']);
  });
  it('does not resolve ambiguous pairs or rows without both fallback identifiers', () => {
    const matches = resolveCataloguePreviewMatches([
      { sku: 'NEW-1', model_code: 'M2', barcode: '234567' },
      { sku: 'NEW-2', model_code: 'M1', barcode: '' },
    ], existing);
    expect(matches).toEqual([null, null]);
  });
  it('marks multiple sheet rows targeting the same variant as unmatched', () => {
    const matches = resolveCataloguePreviewMatches([
      { sku: 'NEW-1', model_code: 'M1', barcode: '123456' },
      { sku: 'NEW-2', model_code: 'M1', barcode: '123456' },
    ], existing);
    expect(matches).toEqual([null, null]);
  });
});

describe('Making repeated SKUs unique', () => {
  it('adds the size to every row of a repeated SKU', () => {
    const { rows, changed } = makeSkusUnique(sheet);
    expect(changed).toBe(7);
    expect(rows.slice(0, 5).map((r) => r.sku)).toEqual(['AL-KURTI-001-M', 'AL-KURTI-001-L', 'AL-KURTI-001-XL', 'AL-KURTI-001-2XL', 'AL-KURTI-001-3XL']);
    expect(catalogueProblems(rows).any).toBe(false);
  });
  it('leaves rows with a unique SKU untouched', () => {
    const rows = [row('A', 'M', 'S1'), row('A', 'L', 'S1'), row('B', 'M', 'S9')];
    const r = makeSkusUnique(rows).rows;
    expect(r.map((x) => x.sku)).toEqual(['S1-M', 'S1-L', 'S9']);
  });
  it('cannot fix rows that repeat the same size, so they stay flagged', () => {
    const r = makeSkusUnique([row('A', 'M', 'S1'), row('A', 'M', 'S1')]).rows;
    expect(catalogueProblems(r).duplicateSkus).toEqual([{ sku: 'S1-M', count: 2 }]);
  });
  it('does not change rows when a size name is blank', () => {
    const r = makeSkusUnique([row('A', '', 'S1'), row('A', ' ', 'S1')]).rows;
    expect(r.map((x) => x.sku)).toEqual(['S1', 'S1']);
  });
});

describe('Branch stock CSV parsing', () => {
  it('reads qty as the target quantity for the selected branch', () => {
    const rows = parseCatalogueCsv(
      'product_name,variant_name,sku,model_code,qty,selling_price,purchase_price,mrp,wholesale_price\nKurti,M,AL-100,MODEL-1,12,1500,900,1800,1300',
      'c0f0ed15-97e4-4859-ac8f-a2d4e81f5b01',
    );
    expect(rows[0]?.opening_stock).toBe(12);
    expect(rows[0]?.selling_price).toBe(1500);
    expect(rows[0]?.model_code).toBe('MODEL-1');
  });
});
