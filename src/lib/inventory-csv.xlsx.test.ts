import { describe, expect, it } from 'vitest';
import { strToU8, unzipSync, zipSync } from 'fflate';
import { makeCatalogueXlsxTemplate, parseCatalogueXlsx } from './inventory-csv';

const businessId = 'c0f0ed15-97e4-4859-ac8f-a2d4e81f5b01';

function workbookWithProductRow() {
  const files = unzipSync(makeCatalogueXlsxTemplate());
  const xml = new TextDecoder().decode(files['xl/worksheets/sheet1.xml']);
  const cell = (ref: string, value: string) =>
    `<c r="${ref}" t="inlineStr"><is><t>${value}</t></is></c>`;
  const product = [
    cell('A2', 'Test Kurti'),
    cell('B2', 'Kurtis'),
    cell('E2', 'TEST-K-001'),
    cell('H2', 'pcs'),
    cell('I2', '4'),
    cell('J2', '2500'),
    cell('K2', '3000'),
    cell('M2', '1500'),
    cell('N2', '2'),
  ].join('');
  files['xl/worksheets/sheet1.xml'] = strToU8(
    xml.replace('</sheetData>', `<row r="2">${product}</row></sheetData>`),
  );
  return zipSync(files).buffer;
}

describe('Catalogue XLSX import', () => {
  it('creates a valid XLSX template with the expected catalogue headers', () => {
    const files = unzipSync(makeCatalogueXlsxTemplate());
    const sheet = new TextDecoder().decode(files['xl/worksheets/sheet1.xml']);
    expect(sheet).toContain('product_name');
    expect(sheet).toContain('sku');
    expect(sheet).toContain('selling_price');
    expect(sheet).toContain('purchase_price');
  });

  it('parses a first-worksheet product row into catalogue fields', () => {
    const rows = parseCatalogueXlsx(workbookWithProductRow(), businessId);
    expect(rows).toHaveLength(1);
    expect(rows[0]).toMatchObject({
      product_name: 'Test Kurti',
      category: 'Kurtis',
      sku: 'TEST-K-001',
      unit: 'pcs',
      opening_stock: 4,
      selling_price: 2500,
      mrp: 3000,
      purchase_price: 1500,
    });
  });

  it('rejects files larger than the documented 1 MB limit', () => {
    expect(() => parseCatalogueXlsx(new ArrayBuffer(1_000_001), businessId))
      .toThrow('Excel file must be 1 MB or smaller.');
  });

  it('rejects invalid workbook data with a controlled error', () => {
    expect(() => parseCatalogueXlsx(new TextEncoder().encode('not an xlsx').buffer, businessId))
      .toThrow();
  });
});
