import { unzipSync, strFromU8, zipSync, strToU8 } from 'fflate';
import Papa from 'papaparse';
import { generateBarcodeFromSkuIfNeeded } from './barcode';
import { catalogueSizesForVariant } from './commerce-schemas';
import { catalogueInput, type CatalogueRow } from './inventory-schemas';

export const catalogueColumns = ['catalogue_serial','product_name','category','variant_name','sizes','sku','model_code','barcode','unit','qty','selling_price','mrp','wholesale_price','purchase_price','reorder_level'];
const headerAliases: Record<string, string[]> = {
 sizes: ['sizes','Available Sizes','Size Options'],
 product_name: ['product_name', 'Item Name', 'item_name', 'Product Name', 'Product', 'Name'],
 category: ['category'],
 variant_name: ['variant_name', 'Variant / Size', 'Variant', 'Size', 'fit_category', 'Fit / Size Category'],
 sku: ['sku', 'Generated SKU', 'Item Code', 'Code'],
 model_code: ['model_code', 'Model Code', 'Model', 'Model No', 'Model Number'],
 barcode: ['barcode'],
 unit: ['unit', 'Primary Unit'],
 selling_price: ['selling_price', 'Selling Price', 'Sales Price', 'Sale Price', 'Sell Price', 'Retail Price', 'Unit Selling Price', 'Selling Price (NPR)', 'Selling Price NPR', 'Selling Price (Rs.)', 'Selling Price Rs', 'Price', 'Rate'],
 mrp: ['mrp', 'MRP', 'M.R.P', 'Maximum Retail Price'],
 wholesale_price: ['wholesale_price', 'Wholesale Price', 'Wholesale Rate'],
 purchase_price: ['purchase_price', 'Purchase Price', 'Cost Price'],
 // qty is the target on-hand quantity for the selected branch; opening_stock remains a supported legacy alias.
 opening_stock: ['opening_stock', 'Opening Stock', 'Opening Qty', 'Master Qty', 'Master Quantity', 'On Hand Qty', 'Qty on Hand', 'qty', 'Qty', 'Quantity', 'Stock', 'Current Stock'],
 description: ['description', 'Description'],
 reorder_level: ['reorder_level', 'Reorder Level', 'Low Stock', 'Low Stock Threshold'],
};
const canonicalHeaders = new Map(Object.entries(headerAliases).flatMap(([column, aliases]) => aliases.map(alias => [alias.toLowerCase(), column] as const)));
function normalizeHeader(header: string, googleSheetMode=false) {
 const trimmed = header.trim();
 if(googleSheetMode&&trimmed.toLowerCase()==='size')return 'size_option';
 return canonicalHeaders.get(trimmed.toLowerCase()) ?? trimmed;
}
function csvNumber(value: string | undefined): number {
 const trimmed = value?.trim() ?? '';
 if (!trimmed) return 0;
 const cleaned = trimmed.replace(/^[\p{L}\p{Sc}]+\.?\s*/u, '').replace(/[,&\s]/g, '').replace(/\/-$/, '');
 // Reject malformed values rather than silently importing a partial number.
 return /^[+-]?(?:\d+(?:\.\d*)?|\.\d+)$/.test(cleaned) ? Number(cleaned) : NaN;
}
/** Auto-made barcodes keep only 12 digits of the SKU, so different SKUs can share one. Those shared auto barcodes are left blank (stickers then use the exact SKU) rather than blocking the whole import. Barcodes typed in the sheet are never touched. */
export function dropCollidingGeneratedBarcodes(rows: CatalogueRow[], supplied: boolean[]): CatalogueRow[] {
 const count=new Map<string,number>(); rows.forEach((r,i)=>{ if(!supplied[i] && r.barcode) count.set(r.barcode,(count.get(r.barcode)??0)+1); });
 return rows.map((r,i)=>!supplied[i] && r.barcode && (count.get(r.barcode)??0)>1 ? {...r,barcode:''} : r);
}
/** Read the first worksheet of a standard .xlsx workbook without uploading the file. */
export function parseCatalogueXlsx(buffer:ArrayBuffer,businessId:string):CatalogueRow[]{
 if(buffer.byteLength>1_000_000)throw new Error('Excel file must be 1 MB or smaller.');
 const files=unzipSync(new Uint8Array(buffer));
 const read=(path:string)=>{const bytes=files[path];if(!bytes)throw new Error('Excel workbook is missing a required worksheet file.');return strFromU8(bytes);};
 const xml=(source:string)=>{const doc=new DOMParser().parseFromString(source,'application/xml');if(doc.querySelector('parsererror'))throw new Error('Excel workbook contains invalid XML.');return doc;};
 const workbook=xml(read('xl/workbook.xml'));const firstSheet=workbook.getElementsByTagName('sheet')[0];
 if(!firstSheet)throw new Error('Excel workbook has no worksheet.');
 const relId=firstSheet.getAttribute('r:id');const rels=xml(read('xl/_rels/workbook.xml.rels'));
 const relation=[...rels.getElementsByTagName('Relationship')].find(el=>el.getAttribute('Id')===relId);const target=relation?.getAttribute('Target');
 if(!target)throw new Error('The first Excel worksheet could not be located.');
 const rawPath=target.startsWith('/')?target.slice(1):'xl/'+target.replace(/^\.\//,'');
 const normalized=rawPath.split('/').reduce<string[]>((parts,part)=>{if(part==='..')parts.pop();else if(part!=='.')parts.push(part);return parts;},[]).join('/');
 const sheet=xml(read(normalized));let shared:string[]=[];
 if(files['xl/sharedStrings.xml'])shared=[...xml(read('xl/sharedStrings.xml')).getElementsByTagName('si')].map(si=>[...si.getElementsByTagName('t')].map(t=>t.textContent??'').join(''));
 const rows=[...sheet.getElementsByTagName('row')].map(row=>{const cells=[...row.getElementsByTagName('c')];const values:string[]=[];
  for(const cell of cells){const ref=cell.getAttribute('r')??'';const letters=ref.match(/^[A-Z]+/)?.[0]??'';let col=0;for(const ch of letters)col=col*26+ch.charCodeAt(0)-64;col--;let value='';const type=cell.getAttribute('t');const v=cell.getElementsByTagName('v')[0]?.textContent??'';
   if(type==='s')value=shared[Number(v)]??'';else if(type==='inlineStr')value=[...cell.getElementsByTagName('t')].map(t=>t.textContent??'').join('');else value=v;if(col>=0)values[col]=value;}
  return values.map(v=>v??'');}).filter(row=>row.some(v=>String(v).trim()));
 if(!rows.length)throw new Error('Excel worksheet is empty.');if(rows.length-1>500)throw new Error('Excel import is limited to 500 data rows per file.');
 return parseCatalogueCsv(Papa.unparse(rows,{escapeFormulae:true}),businessId);
}
export function makeCatalogueXlsxTemplate():Uint8Array{
 const headers=catalogueColumns.filter(c=>c!=='catalogue_serial');
 const cell=(value:string,ref:string)=>'<c r="'+ref+'" t="inlineStr"><is><t>'+value+'</t></is></c>';
 const letters=(n:number)=>{let out='';for(n++;n;n=Math.floor((n-1)/26))out=String.fromCharCode(65+(n-1)%26)+out;return out;};
 const cells=headers.map((h,i)=>cell(h,letters(i)+'1')).join('');
 const sheet='<?xml version="1.0" encoding="UTF-8" standalone="yes"?><worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData><row r="1">'+cells+'</row></sheetData></worksheet>';
 const workbook='<?xml version="1.0" encoding="UTF-8" standalone="yes"?><workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets><sheet name="Products" sheetId="1" r:id="rId1"/></sheets></workbook>';
 const rels='<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/></Relationships>';
 const rootRels='<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>';
 const types='<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/></Types>';
 return zipSync({'[Content_Types].xml':strToU8(types),'_rels/.rels':strToU8(rootRels),'xl/workbook.xml':strToU8(workbook),'xl/_rels/workbook.xml.rels':strToU8(rels),'xl/worksheets/sheet1.xml':strToU8(sheet)});
}
export function parseCatalogueCsv(text:string, businessId:string, googleSheetMode=false): CatalogueRow[] {
 const parsed = Papa.parse<Record<string,string>>(text, {header:true,skipEmptyLines:'greedy',transformHeader:header=>normalizeHeader(header,googleSheetMode)});
 const firstError=parsed.errors[0];
 if(firstError) throw new Error(`CSV row ${ (firstError.row ?? 0)+2 }: ${firstError.message}`);
 if((!googleSheetMode && !parsed.meta.fields?.includes('product_name')) || !parsed.meta.fields?.includes('sku')) throw new Error(googleSheetMode ? 'Google Sheets import requires a sku column.' : 'CSV requires product_name and sku columns.');
 const hasSellingPriceColumn=parsed.meta.fields.includes('selling_price');
 if(googleSheetMode && hasSellingPriceColumn){
  const invalidPriceRow=parsed.data.findIndex(row=>!row['selling_price']?.trim() || !Number.isFinite(csvNumber(row['selling_price'])) || csvNumber(row['selling_price'])<0);
  if(invalidPriceRow>=0) throw new Error(`Google Sheets row ${invalidPriceRow+2} has a blank or invalid Selling Price. Correct the price before confirming import. No rows were imported.`);
 }
 const supplied=parsed.data.map(r=>!!r['barcode']?.trim());
 const rows=catalogueInput.parse({businessId,rows:parsed.data.map(r => {
   // Karobar sheets list one row per size; group them by Description and use the SKU suffix as the size.
   const group=r['description']?.trim(); const sku=r['sku']?.trim() ?? ''; const explicit=r['variant_name']?.trim(); const sizeColumn=r['size_option']?.trim();
   const isSizeLabel=(value:string)=>/^(?:XXS|XS|S|M|L|XL|[2-9]XL|10XL|FREE\s*SIZE|ONE\s*SIZE|\d{2})$/i.test(value.trim());
   // Auraluxe's master sheet stores a comma-separated size list in variant_name (for example, "M, L, XL, 2XL"). Treat a list of valid size labels as the product's saved POS sizes, not as one variant label.
   const explicitSizeList=googleSheetMode&&!!explicit&&explicit.split(',').map(value=>value.trim()).filter(Boolean).length>1&&explicit.split(',').every(value=>isSizeLabel(value));
   const explicitIsSize=googleSheetMode&&!!explicit&&(isSizeLabel(explicit)||explicitSizeList); const columnIsSize=googleSheetMode&&!!sizeColumn&&isSizeLabel(sizeColumn);
   const variantName=googleSheetMode&&(explicitIsSize||columnIsSize)?'Standard':explicit||sizeColumn||(!group?'Standard':(()=>{const cut=sku.lastIndexOf('-');return cut>0&&cut<sku.length-1?sku.slice(cut+1):'Standard';})());
   const rowSizes=r['sizes']?.trim() || (googleSheetMode&&explicitSizeList?explicit.split(',').map(value=>value.trim()).join(', '):'') || (googleSheetMode&&explicitIsSize?explicit:'') || (googleSheetMode&&sizeColumn?sizeColumn:'') || catalogueSizesForVariant(variantName,r['category']).join(', ');
   return {
     ...r,
     product_name: (group || r['product_name']?.trim() || r['sku']?.trim() || ''),
     ...(googleSheetMode ? { product_name_supplied: !!r['product_name']?.trim() || !!group } : {}),
     variant_name:variantName,
     ...(googleSheetMode ? { variant_name_supplied: !!explicit || !!sizeColumn } : {}),
     sizes:rowSizes,
     sku: r['sku']?.trim() || '',
     model_code: r['model_code']?.trim() || '',
     barcode: generateBarcodeFromSkuIfNeeded(r['sku'] ?? '', r['barcode']?.trim() || ''),
     unit: r['unit']?.trim() || 'pcs',
     selling_price: csvNumber(r['selling_price']),
     ...(googleSheetMode ? { selling_price_supplied: hasSellingPriceColumn } : {}),
     mrp: csvNumber(r['mrp']),
     wholesale_price: csvNumber(r['wholesale_price']),
     reorder_level: csvNumber(r['reorder_level']),
     opening_stock: csvNumber(r['opening_stock']),
     purchase_price: csvNumber(r['purchase_price'])
   };
 })}).rows;
 if(!googleSheetMode)return dropCollidingGeneratedBarcodes(rows,supplied);
 // A Google Sheet may provide one row per size/SKU. Merge those size labels onto the shared product record so every SKU for that product exposes the same POS size choices.
 const sizesByProduct=new Map<string,string[]>();
 for(const row of rows){const key=`${row.product_name.trim().toLowerCase()}::${row.category.trim().toLowerCase()}::${row.variant_name.trim().toLowerCase()}`;const sizes=sizesByProduct.get(key)??[];for(const size of row.sizes.split(',').map(value=>value.trim()).filter(Boolean)){if(!sizes.some(existing=>existing.toLowerCase()===size.toLowerCase()))sizes.push(size);}sizesByProduct.set(key,sizes);}
 const withProductSizes=rows.map(row=>{const key=`${row.product_name.trim().toLowerCase()}::${row.category.trim().toLowerCase()}::${row.variant_name.trim().toLowerCase()}`;return {...row,sizes:(sizesByProduct.get(key)??[]).join(', ')};});
 return dropCollidingGeneratedBarcodes(withProductSizes,supplied);
}
export function makeCsv(rows: Record<string, unknown>[], fields?:string[]) { return Papa.unparse(rows, {escapeFormulae:true,columns:fields}); }
export function makeCatalogueCsv(rows: Record<string, unknown>[], canViewPurchasePrice: boolean) {
 return makeCsv(rows, catalogueColumns.filter(column => canViewPurchasePrice || column !== 'purchase_price'));
}

type SheetRow = { product_name: string; variant_name: string; sku: string; barcode: string };
export type CatalogueProblems = { duplicateSkus: { sku: string; count: number }[]; duplicateBarcodes: string[]; any: boolean };

/** Existing SKUs are valid update targets; only ambiguous duplicate rows/barcodes block an import. */
export function catalogueProblems(rows: SheetRow[]): CatalogueProblems {
  const seen = new Map<string, number>(); const barcodes = new Map<string, number>();
  for (const r of rows) {
    seen.set(r.sku, (seen.get(r.sku) ?? 0) + 1);
    if (r.barcode) barcodes.set(r.barcode, (barcodes.get(r.barcode) ?? 0) + 1);
  }
  const duplicateSkus = [...seen].filter(([, n]) => n > 1).map(([sku, count]) => ({ sku, count }));
  const duplicateBarcodes = [...barcodes].filter(([, n]) => n > 1).map(([b]) => b);
  return { duplicateSkus, duplicateBarcodes, any: duplicateSkus.length + duplicateBarcodes.length > 0 };
}

/** Resolve sheet preview rows using the same identity rules as the matching-only import RPC. Exact SKU wins; fallback requires a unique model-code + barcode pair. Rows resolving to the same variant are all treated as unmatched. */
export type CatalogueMatchIdentity = { id: string; sku: string; model_code: string | null; barcode: string | null };
export function resolveCataloguePreviewMatches<T extends CatalogueMatchIdentity>(
  rows: Pick<CatalogueRow, 'sku' | 'model_code' | 'barcode'>[],
  existing: T[],
): (T | null)[] {
  const resolved = rows.map(row => {
    const sku = row.sku.trim().toLowerCase();
    const exact = existing.filter(item => item.sku.trim().toLowerCase() === sku);
    if (exact.length === 1) return exact[0]!;
    if (exact.length > 1) return null;
    const model = row.model_code.trim().toLowerCase();
    const barcode = row.barcode.replace(/\\s+/g, '').toLowerCase();
    if (!model || !barcode) return null;
    const fallback = existing.filter(item =>
      (item.model_code ?? '').trim().toLowerCase() === model &&
      (item.barcode ?? '').replace(/\\s+/g, '').toLowerCase() === barcode
    );
    return fallback.length === 1 ? fallback[0]! : null;
  });
  const uses = new Map<string, number>();
  for (const item of resolved) if (item) uses.set(item.id, (uses.get(item.id) ?? 0) + 1);
  return resolved.map(item => item && uses.get(item.id) === 1 ? item : null);
}

const suffixOf = (variant: string) => variant.trim().toUpperCase().replace(/[^A-Z0-9]+/g, '-').replace(/^-+|-+$/g, '');

/** Gives each row of a repeated SKU its own SKU by adding the variant (size) name: AL-KURTI-001 becomes AL-KURTI-001-M, AL-KURTI-001-L. Other rows are untouched. */
export function makeSkusUnique<T extends { sku: string; variant_name: string }>(rows: T[]): { rows: T[]; changed: number } {
  const counts = new Map<string, number>();
  for (const r of rows) counts.set(r.sku, (counts.get(r.sku) ?? 0) + 1);
  let changed = 0;
  const out = rows.map((r) => {
    const suffix = suffixOf(r.variant_name);
    if ((counts.get(r.sku) ?? 0) < 2 || !suffix) return r;
    changed++;
    return { ...r, sku: `${r.sku}-${suffix}` };
  });
  return { rows: out, changed };
}
