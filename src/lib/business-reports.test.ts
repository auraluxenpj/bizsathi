import {describe,it,expect} from 'vitest';
import Decimal from 'decimal.js';
import {buildBusinessReport,paginateRows,supportsUser,exportReportRows,reportContext,reportSummary,reportViews,type BusinessSnapshot} from './business-reports';
import type {ReportInput} from './accounting';
import {makeCsv} from './inventory-csv';
const f:ReportInput={businessId:'b',from:'2026-02-01',to:'2026-02-28',view:'sales',account:'all',page:1,export:false};
const doc=(id:string,actor_id:string,kind='sale',source_id:string|null=null,total='100')=>({id,business_id:'b',branch_id:'br',actor_id,kind,source_id,status:'confirmed',document_date:'2026-02-01',reference:id,party_id:'c',subtotal:total,tax:'0',total});
const movement=(id:string,date:string,quantity:string,actor_id='u')=>({id,business_id:'b',branch_id:'br',variant_id:'v',quantity,kind:'receive',reference:id,reason:'Test',actor_id,created_at:`${date}T00:00:00Z`,movement_date:date,source_id:id,source_type:'stock'});
const s:BusinessSnapshot={timezone:'Asia/Kathmandu',currency:'NPR',journals:[],documents:[],payments:[],vouchers:[],counters:[],parties:[{id:'c',name:'Customer',kind:'customer'},{id:'p',name:'Supplier',kind:'supplier'}],branches:[{id:'br',name:'Branch'}],periods:[],users:[{id:'u',name:'User'},{id:'other',name:'Other'}],variants:[{id:'v',business_id:'b',name:'Item',sku:'SKU',unit:'pcs',reorder_level:'3',is_active:true}],movements:[]};
describe('Business report filters and exports',()=>{
 it('reports inventory carrying value only when cost events tie to the quantity ledger',()=>{
  const data={...s,movements:[movement('opening','2026-02-01','10'),movement('sale','2026-02-02','-2')]};
  const events=[
   {business_id:'b',branch_id:'br',variant_id:'v',event_type:'opening',quantity_delta:'10',value_delta:'1000',unit_cost:'100',valuation_status:'valued' as const,event_date:'2026-02-01',event_at:'2026-02-01T00:00:00Z',source_id:'opening'},
   {business_id:'b',branch_id:'br',variant_id:'v',event_type:'sale',quantity_delta:'-2',value_delta:'-200',unit_cost:'100',valuation_status:'valued' as const,event_date:'2026-02-02',event_at:'2026-02-02T00:00:00Z',source_id:'sale'},
  ];
  const result=buildBusinessReport(data,{...f,view:'valuation'},[],new Map(),false,events);
  expect(result.rows[0]).toMatchObject({'On hand':'8.000','Average unit cost':'100.0000','Inventory value':'800.00','Valuation status':'Valued'});
  expect(reportSummary(result.rows,'valuation')).toEqual({'Inventory value total':'800.00'});
  const mismatch=buildBusinessReport(data,{...f,view:'valuation'},[],new Map(),false,[{...events[0]!,quantity_delta:'9'},events[1]!]);
  expect(mismatch.rows).toHaveLength(0);
  expect(mismatch.notice).toMatch(/Quantity\/cost mismatches: 1/);
  const unvalued=buildBusinessReport(data,{...f,view:'valuation'},[],new Map(),false,[{...events[0]!,valuation_status:'unvalued'},events[1]!]);
  expect(unvalued.rows).toHaveLength(0);
  expect(unvalued.notice).toMatch(/unvalued or blocked positions: 1/);
 });

 it('every report isolates the selected branch and end date in totals and exports',()=>{const j=jr('j','cash','10','0');const baseline={...s,documents:[doc('one','u')],journals:[j],movements:[movement('one','2026-02-01','2')]};const noisy={...baseline,documents:[...baseline.documents,{...doc('foreign','u'),branch_id:'other'},{...doc('future','u'),document_date:'2026-03-01'}],journals:[j,{...j,id:'foreign',branch_id:'other',debit:'900'},{...j,id:'future',entry_date:'2026-03-01',debit:'900'}],movements:[...baseline.movements,{...movement('foreign','2026-02-01','900'),branch_id:'other'},movement('future','2026-03-01','900')]};for(const [view] of reportViews){const filter={...f,view,branchId:'br',partyId:'c'};const clean=buildBusinessReport(baseline,filter);const actual=buildBusinessReport(noisy,filter);expect(actual.rows,view).toEqual(clean.rows);expect(actual.totals,view).toEqual(clean.totals);const exported=exportReportRows(actual.rows,reportContext(filter,s));for(const row of exported){expect(row['Branch filter']).toBe('Branch');expect(row['From']).toBe('2026-02-01');expect(row['Through']).toBe('2026-02-28');}}});
 it('calculates P&L only from reconciled moving-average COGS and classified expense postings',()=>{
  const sale=doc('sale','u','sale',null,'500');
  const journal={id:'rent',business_id:'b',branch_id:'br',entry_date:'2026-02-02',created_at:'2026-02-02',account_code:'expense_rent',source_id:'voucher-1',source_type:'voucher',debit:'50',credit:'0',actor_id:'u'};
  const incomeJournal={id:'interest',business_id:'b',branch_id:'br',entry_date:'2026-02-03',created_at:'2026-02-03',account_code:'income_interest',source_id:'income-voucher',source_type:'voucher',debit:'0',credit:'25',actor_id:'u'};
  const incomeVoucher={id:'income-voucher',business_id:'b',branch_id:'br',kind:'other_income',voucher_date:'2026-02-03',reference:'INC-1',reason:'Bank interest received',reverses_id:null,actor_id:'u'};
  const movements=[movement('opening','2026-02-01','10'),{...movement('sale-move','2026-02-02','-2'),source_type:'commerce',source_id:'sale'}];
  const events=[
   {business_id:'b',branch_id:'br',variant_id:'v',event_type:'opening',quantity_delta:'10',value_delta:'1000',unit_cost:'100',valuation_status:'valued' as const,event_date:'2026-02-01',event_at:'2026-02-01T00:00:00Z',source_id:'opening'},
   {business_id:'b',branch_id:'br',variant_id:'v',event_type:'sale',quantity_delta:'-2',value_delta:'-200',unit_cost:'100',valuation_status:'valued' as const,event_date:'2026-02-02',event_at:'2026-02-02T00:00:00Z',source_id:'sale-move'},
  ];
  const result=buildBusinessReport({...s,documents:[sale],journals:[journal,incomeJournal],vouchers:[incomeVoucher],movements},{...f,view:'profit'},[],new Map(),false,events);
  expect(result.rows).toEqual([
   {Line:'Net sales (excluding VAT)',Amount:'500.00'},
   {Line:'Cost of goods sold',Amount:'200.00'},
   {Line:'Gross profit',Amount:'300.00'},
   {Line:'Interest income',Amount:'25.00'},
   {Line:'Total other income',Amount:'25.00'},
   {Line:'Rent expense',Amount:'50.00'},
   {Line:'Total operating expenses',Amount:'50.00'},
   {Line:'Net profit',Amount:'275.00'},
  ]);
  expect(reportSummary(result.rows,'profit')).toEqual({'Net profit':'275.00'});
  const blocked=buildBusinessReport({...s,documents:[sale],journals:[journal],movements:[...movements,movement('adjustment','2026-02-03','1')]},{...f,view:'profit'},[],new Map(),false,[...events,{...events[1]!,event_type:'positive_adjustment',quantity_delta:'1',value_delta:'100',source_id:'adjustment'}]);
  expect(blocked.rows).toHaveLength(0);
  expect(blocked.notice).toMatch(/stock adjustments or website stock movements/i);
 });
 it('outstanding date range selects invoices but keeps their linked settlements through the end date',()=>{const data={...s,documents:[{...doc('old','u'),document_date:'2026-01-31'},doc('in','u')],payments:[{id:'p',business_id:'b',branch_id:'br',document_id:'in',payment_date:'2026-02-28',reference:'p',amount:'40',direction:'in',method:'cash'}]};for(const view of ['outstanding','receivables','payables'] as const){const docs=view==='payables'?data.documents.map(d=>({...d,kind:'purchase'})):data.documents;const result=buildBusinessReport({...data,documents:docs},{...f,view});expect(result.rows.map(r=>r['Reference'])).toEqual(['in']);expect(reportSummary(result.rows,view)).toEqual({'Outstanding / credit total':'60.00'});}});
 it('summary totals include all matching rows rather than just the displayed page',()=>{const rows=Array.from({length:65},()=>({Total:'1.01',Net:'1.01',Tax:'0',Profit:'0'}));expect(reportSummary(rows,'sales')['Total total']).toBe('65.65');expect(paginateRows(rows,1,false).rows).toHaveLength(50);});
 it('filters sales by original posting user with inclusive dates',()=>{const result=buildBusinessReport({...s,documents:[doc('one','u'),doc('two','other'),{...doc('late','u'),document_date:'2026-03-01'}]},{...f,userId:'u'});expect(result.rows.map(r=>r['Reference'])).toEqual(['one']);expect(result.rows[0]?.['Posted by']).toBe('User');});
 it('keeps the sales register free of unvalidated cost and profit figures',()=>{const result=buildBusinessReport({...s,documents:[doc('one','u')]},{...f});expect(result.rows[0]).not.toHaveProperty('Profit');expect(result.rows[0]).not.toHaveProperty('Cost (last purchase)');expect(result.notice).toMatch(/Profit is not included until costing is validated/);});
 it('keeps other users payments, returns and refunds in creator-filtered receivables',()=>{const payments=[{id:'pay',business_id:'b',branch_id:'br',document_id:'one',payment_date:'2026-02-02',reference:'pay',amount:'80',direction:'in',method:'bank',actor_id:'other'},{id:'refund',business_id:'b',branch_id:'br',document_id:'return',payment_date:'2026-02-03',reference:'refund',amount:'10',direction:'out',method:'bank',actor_id:'other'}];const result=buildBusinessReport({...s,documents:[doc('one','u'),doc('return','other','sale_return','one','40'),doc('unrelated','other')],payments},{...f,view:'receivables',userId:'u'});expect(result.rows).toHaveLength(1);expect(result.rows[0]?.['Outstanding / credit']).toBe('-10.00');});
 it('separates receivables from payables',()=>{const data={...s,documents:[doc('one','u'),doc('purchase','u','purchase')]};expect(buildBusinessReport(data,{...f,view:'receivables'}).rows[0]?.['Kind']).toBe('sale');expect(buildBusinessReport(data,{...f,view:'payables'}).rows[0]?.['Kind']).toBe('purchase');});
 it('uses local stock dates and inclusive boundaries, not UTC timestamps',()=>{const local={...movement('boundary','2026-02-01','2'),created_at:'2026-01-31T19:00:00Z'};const result=buildBusinessReport({...s,movements:[local,movement('end','2026-02-28','1'),movement('late','2026-03-01','999'),movement('other','2026-02-01','10','other')]},{...f,view:'stock',userId:'u'});expect(result.rows.map(r=>r['Reference'])).toEqual(['boundary','end']);expect(result.rows[0]).toMatchObject({Direction:'Stock In',Quantity:'2.000','Balance after':'2.000'});expect(result.rows[1]).toMatchObject({Direction:'Stock In',Quantity:'1.000','Balance after':'13.000'});expect(reportSummary(result.rows,'stock')).toEqual({'Stock In total':'3.000','Stock Out total':'0.000'});});
 it('stock quantity report reconciles opening, incoming, outgoing and closing stock by branch',()=>{
  const data={...s,movements:[movement('opening','2026-01-31','5'),movement('receipt','2026-02-03','4'),movement('sale','2026-02-10','-3'),movement('future','2026-03-01','100'),{...movement('other-branch','2026-02-04','50'),branch_id:'other'}]};
  const result=buildBusinessReport(data,{...f,view:'stock_quantity'});
  expect(result.rows).toEqual([{'Item Name':'Item',SKU:'SKU',Branch:'Branch','Opening Stock':'5.000','Quantity In':'4.000','Quantity Out':'3.000','Closing Quantity':'6.000',Unit:'pcs'}]);
  expect(reportSummary(result.rows,'stock_quantity')).toEqual({'Opening Stock total':'5.000','Quantity In total':'4.000','Quantity Out total':'3.000','Closing Quantity total':'6.000'});
  expect(supportsUser('stock_quantity')).toBe(false);
 });
 it('low stock includes pre-range and all-user movements but excludes future/other-branch movements',()=>{const data={...s,movements:[movement('open','2026-01-01','5'),movement('sale','2026-02-01','-3','other'),movement('future','2026-03-01','100'),{...movement('other','2026-02-01','100'),branch_id:'other'}]};const result=buildBusinessReport(data,{...f,view:'lowstock',userId:'u'});expect(result.rows[0]?.['On hand']).toBe('2.000');expect(supportsUser('lowstock')).toBe(false);});
 it('dedicated customer and supplier ledgers reject wrong party kind',()=>{const journal={id:'j',business_id:'b',branch_id:'br',entry_date:'2026-02-01',created_at:'2026-02-01',account_code:'receivable',source_id:'one',source_type:'document',debit:'100',credit:'0',actor_id:'u'};const data={...s,documents:[doc('one','u')],journals:[journal]};expect(buildBusinessReport(data,{...f,view:'customer',partyId:'c'}).rows).toHaveLength(2);expect(buildBusinessReport(data,{...f,view:'supplier',partyId:'c'}).rows).toHaveLength(0);});

 it('summarizes customer statements as opening due, bills, receipts and closing due',()=>{
  const rows=[
   {'Source type':'opening','Running signed':'100.00',Debit:'',Credit:''},
   {'Source type':'document','Running signed':'150.00',Debit:'50.00',Credit:'0.00'},
   {'Source type':'payment','Running signed':'120.00',Debit:'0.00',Credit:'30.00'},
   {'Source type':'document','Running signed':'110.00',Debit:'0.00',Credit:'10.00'},
  ];
  expect(reportSummary(rows,'customer')).toEqual({
   'Opening customer due':'100.00',
   'Customer bills & adjustments':'50.00',
   'Receipts & credits':'40.00',
   'Customer owes business':'110.00',
  });
 });
 it('summarizes supplier statements in the direction of money owed to suppliers',()=>{
  const rows=[
   {'Source type':'opening','Running signed':'-200.00',Debit:'',Credit:''},
   {'Source type':'document','Running signed':'-280.00',Debit:'0.00',Credit:'80.00'},
   {'Source type':'payment','Running signed':'-230.00',Debit:'50.00',Credit:'0.00'},
   {'Source type':'document','Running signed':'-220.00',Debit:'10.00',Credit:'0.00'},
  ];
  expect(reportSummary(rows,'supplier')).toEqual({
   'Opening payable to supplier':'200.00',
   'Supplier bills & credits':'80.00',
   'Payments & returns':'60.00',
   'Business owes supplier':'220.00',
  });
 });
 it('labels customer credits and supplier advances instead of presenting negative balances',()=>{
  const customer=[{'Source type':'opening','Running signed':'-25.00',Debit:'',Credit:''}];
  const supplier=[{'Source type':'opening','Running signed':'35.00',Debit:'',Credit:''}];
  expect(reportSummary(customer,'customer')).toEqual({
   'Opening customer credit':'25.00',
   'Customer bills & adjustments':'0.00',
   'Receipts & credits':'0.00',
   'Business owes customer':'25.00',
  });
  expect(reportSummary(supplier,'supplier')).toEqual({
   'Opening supplier advance':'35.00',
   'Supplier bills & credits':'0.00',
   'Payments & returns':'0.00',
   'Supplier advance / credit':'35.00',
  });
 });

 it('whole trial balance cannot omit other users balanced entries',()=>{const journals=[{id:'d',business_id:'b',branch_id:'br',entry_date:'2026-02-01',created_at:'2026-02-01',account_code:'bank',source_id:'x',source_type:'document',debit:'10.01',credit:'0',actor_id:'other'},{id:'c',business_id:'b',branch_id:'br',entry_date:'2026-02-01',created_at:'2026-02-01',account_code:'sales',source_id:'x',source_type:'document',debit:'0',credit:'10.01',actor_id:'other'}];expect(buildBusinessReport({...s,journals},{...f,view:'trial',userId:'u'}).totals).toEqual({debit:'10.01',credit:'10.01',difference:'0.00'});});
 it('keeps complete export rows independently of screen pagination',()=>{const rows=Array.from({length:65},(_,i)=>({Reference:String(i)}));expect(paginateRows(rows,1,false).rows).toHaveLength(50);expect(paginateRows(rows,2,false).rows).toHaveLength(15);expect(paginateRows(rows,2,true).rows).toHaveLength(65);expect(paginateRows(rows,2,true).total).toBe(65);});
 it('formula-safe exports retain context and identifiers',()=>{const csv=makeCsv([{Report:'Sales',From:f.from,Reference:'=SUM(1,1)','Source ID':'id'}]);expect(csv).toContain("'=SUM");expect(csv).toContain('2026-02-01');expect(csv).toContain('Source ID');});
 it('exports attribution columns present after an opening row',()=>{const rows=exportReportRows([{Date:f.from,Reference:'Opening'},{Date:f.to,Reference:'Invoice','User ID':'u','Posted by':'User'}],{Report:'Ledger'});expect(rows[0]?.['User ID']).toBe('');expect(makeCsv(rows)).toContain('User ID');expect(rows[1]?.['User ID']).toBe('u');});
 it('prior party postings still produce an opening row with no in-range activity',()=>{const journal={id:'j',business_id:'b',branch_id:'br',entry_date:'2026-01-01',created_at:'2026-01-01',account_code:'receivable',source_id:'one',source_type:'document',debit:'100',credit:'0',actor_id:'u'};const result=buildBusinessReport({...s,documents:[doc('one','u')],journals:[journal]},{...f,view:'customer',partyId:'c'});expect(result.rows).toHaveLength(1);expect(result.rows[0]?.['Running signed']).toBe('100.00');});
});const jr=(id:string,account_code:string,debit:string,credit:string,entry_date='2026-02-05')=>({id,business_id:'b',branch_id:'br',entry_date,created_at:entry_date,account_code,source_id:id,source_type:'document',debit,credit,actor_id:'u'});
describe('Karobar reports',()=>{

 it('costing readiness audit reports movement and source coverage without guessing costs',()=>{
  const data={...s,branches:[{id:'br',name:'Nepalgunj'}],movements:[movement('open','2026-01-01','5'),{...movement('sale','2026-02-01','-2'),source_type:'document',kind:'sale'}]};
  const docs=[{id:'p',kind:'purchase',branch_id:'br',document_date:'2026-01-01',lines:[{variantId:'v',quantity:5,price:100,discount:0}]},{id:'g',kind:'goods_receipt',branch_id:'br',document_date:'2026-01-02',lines:[{variantId:'v',quantity:5,price:100,discount:0}]},{id:'s',kind:'sale',branch_id:'br',document_date:'2026-02-01',lines:[{variantId:'v',quantity:2,price:200,discount:0}]}];
  const r=buildBusinessReport(data,{...f,view:'costing'},docs);
  expect(r.rows).toHaveLength(1);
  expect(r.rows[0]).toMatchObject({Branch:'Nepalgunj',SKU:'SKU','On hand':'3.000','Stock movements':'2','Purchase lines':'1','Goods receipt lines':'1','Sale lines':'1','Cost status':'Cost details restricted'});
  expect(r.notice).toMatch(/Purchase cost details are restricted/);
  expect(supportsUser('costing')).toBe(false);
 });
 it('shows indicative synced stock cost only to members with purchase-price permission and flags cost above selling price',()=>{
  const data={...s,branches:[{id:'br',name:'Nepalgunj'}],movements:[movement('open','2026-01-01','3')]};
  const costs=new Map([['v',{purchasePrice:new Decimal(120),sellingPrice:new Decimal(100)}]]);
  const visible=buildBusinessReport(data,{...f,view:'costing'},[],costs,true);
  expect(visible.rows[0]).toMatchObject({'Catalogue purchase price (reference only)':'120.00','Reference amount at catalogue prices (not valuation)':'360.00','Reference check':'Review: catalogue price exceeds selling price','Cost status':'Catalogue price exists; opening cost unverified'});
  expect(visible.notice).toMatch(/Reference amount at catalogue prices \(NOT inventory valuation\): NPR 360.00/);
  expect(visible.notice).toMatch(/not an approved opening cost/i);
  const hidden=buildBusinessReport(data,{...f,view:'costing'},[],costs,false);
  expect(hidden.rows[0]).not.toHaveProperty('Purchase cost (synced)');
  expect(hidden.rows[0]?.['Cost status']).toBe('Cost details restricted');
 });
 it('blocks P&L when a confirmed sale has no matching valued cost event',()=>{const sale=doc('sale','u','sale',null,'500');const r=buildBusinessReport({...s,documents:[sale],journals:[jr('e','expense_rent','100','0')]},{...f,view:'profit'});expect(r.rows).toEqual([]);expect(r.hasRecords).toBe(false);expect(r.notice).toMatch(/matching valued cost event/i);});
 it('does not present quantity-on-hand as inventory valuation without approved costs',()=>{const r=buildBusinessReport({...s,movements:[movement('m','2026-02-01','3')]},{...f,view:'valuation'});expect(r.rows).toEqual([]);expect(r.hasRecords).toBe(false);expect(r.notice).toMatch(/Quantity\/cost mismatches: 1/i);});
 it('business status totals cash, banks and receivables as at the end date',()=>{const r=buildBusinessReport({...s,journals:[jr('a','cash','300','0'),jr('b','wallet','50','0'),jr('c','bank','20','0'),jr('d','receivable','80','0'),jr('late','cash','999','0','2026-03-01')]},{...f,view:'balance'}).rows;expect(r[0]?.['Value']).toBe('300.00');expect(r[1]?.['Value']).toBe('70.00');expect(r[2]?.['Value']).toBe('80.00');});
 it('requires explicit staff selection before returning staff activity',()=>{const result=buildBusinessReport({...s,documents:[doc('one','u')]},{...f,view:'staff'});expect(result.rows).toEqual([]);expect(result.hasRecords).toBe(false);expect(result.notice).toMatch(/select a staff member/i);expect(reportContext({...f,view:'staff'},s)['User filter']).toBe('Staff member not selected');});
 it('shows transaction-level staff activity and distinct totals',()=>{const pay={id:'pay',business_id:'b',branch_id:'br',document_id:'one',payment_date:'2026-02-02',reference:'pay',amount:'60',direction:'in',method:'cash',actor_id:'u'};const result=buildBusinessReport({...s,documents:[doc('one','u'),doc('two','u')],payments:[pay]},{...f,view:'staff',userId:'u'});expect(result.rows).toHaveLength(3);expect(result.rows.filter(r=>r.Type==='Sales invoice')).toHaveLength(2);expect(result.rows.find(r=>r.Type==='Payment received')).toMatchObject({'Staff member':'User','Money in':'60.00'});expect(reportSummary(result.rows,'staff')).toMatchObject({Transactions:'3','Sales net of returns':'200.00','Payments received':'60.00'});});
 it('applies Posted by and transaction-type filters to staff activity',()=>{const payments=[{id:'p1',business_id:'b',branch_id:'br',document_id:'sale',payment_date:'2026-02-02',reference:'p1',amount:'60',direction:'in',method:'cash',actor_id:'u'},{id:'p2',business_id:'b',branch_id:'br',document_id:'sale',payment_date:'2026-02-03',reference:'p2',amount:'20',direction:'in',method:'bank',actor_id:'other'}];const data={...s,documents:[doc('sale','u'),doc('other-sale','other')],payments};const all=buildBusinessReport(data,{...f,view:'staff'}).rows;expect(all).toHaveLength(0);const postedByUser=buildBusinessReport(data,{...f,view:'staff',userId:'u'}).rows;expect(postedByUser).toHaveLength(2);expect(postedByUser.every(r=>r['Staff member']==='User')).toBe(true);const paymentsOnly=buildBusinessReport(data,{...f,view:'staff',userId:'u',account:'payment_in'}).rows;expect(paymentsOnly).toHaveLength(1);expect(paymentsOnly.every(r=>r.Type==='Payment received')).toBe(true);expect(supportsUser('staff')).toBe(true);});
 it('cash statement shows opening balance, money in/out and a running cash balance',()=>{const r=buildBusinessReport({...s,journals:[jr('o','cash','100','0','2026-01-20'),jr('a','cash','50','0'),jr('b','cash','0','20'),jr('bank','bank','500','0')]},{...f,view:'cash'});expect(r.rows).toHaveLength(3);expect(r.rows[0]).toMatchObject({Particular:'Opening balance',Balance:'100.00'});expect(r.rows[1]).toMatchObject({'Money In':'50.00','Money Out':'0.00',Balance:'150.00'});expect(r.rows[2]).toMatchObject({'Money In':'0.00','Money Out':'20.00',Balance:'130.00'});expect(r.summary).toEqual({'Opening Balance':'100.00','Money In':'50.00','Money Out':'20.00','Closing Balance':'130.00'});});
 it('cash statement applies branch scope to opening and period balances',()=>{const r=buildBusinessReport({...s,journals:[jr('open','cash','100','0','2026-01-20'),jr('period','cash','25','0'),{...jr('other','cash','900','0'),branch_id:'other'}]},{...f,view:'cash',branchId:'br'});expect(r.summary).toEqual({'Opening Balance':'100.00','Money In':'25.00','Money Out':'0.00','Closing Balance':'125.00'});});
 it('day book separates bill values from actual payments and expense postings',()=>{const payment={id:'pay',business_id:'b',branch_id:'br',document_id:'one',payment_date:'2026-02-02',reference:'PAY-1',amount:'25',direction:'in',method:'cash',actor_id:'u'};const result=buildBusinessReport({...s,documents:[doc('one','u'),doc('buy','u','purchase',null,'40')],payments:[payment]},{...f,view:'daybook'});expect(result.rows.at(-1)).toMatchObject({Type:'TOTAL','Sales / return value':'100.00','Purchase / return value':'40.00','Money in':'25.00','Money out':'0.00','Expense amount':'0.00'});expect(result.rows.find(r=>r.Type==='Sale bill')?.['Money in']).toBe('');expect(result.notice).toMatch(/shown separately/);});

 it('reports purchase tax from confirmed purchase bills and reverses purchase returns',()=>{
  const data={...s,documents:[{...doc('buy','u','purchase',null,'100'),subtotal:'100',tax:'13',total:'113'},{...doc('ret','u','purchase_return','buy','20'),subtotal:'20',tax:'2.6',total:'22.6'}]};
  const result=buildBusinessReport(data,{...f,view:'purchase_tax'});
  expect(result.rows).toEqual([expect.objectContaining({Reference:'buy',Net:'100.00',Tax:'13.00',Total:'113.00'}),expect.objectContaining({Reference:'ret',Net:'-20.00',Tax:'-2.60',Total:'-22.60'})]);
  expect(result.notice).toMatch(/not a statutory tax filing/i);
 });
 it('groups invoice-line discounts by party and does not double-count loyalty redemption',()=>{
  const docs=[{id:'sale',kind:'sale',document_date:'2026-02-01',branch_id:'br',lines:[{variantId:'v',quantity:2,price:100,discount:25,loyaltyDiscount:10}]}];
  const result=buildBusinessReport({...s,documents:[doc('sale','u')]},{...f,view:'discounts'},docs);
  expect(result.rows).toEqual([{'Party Name':'Customer','Total Sales Discount':'25.00','Total Purchase Discount':'0.00'}]);
  expect(result.notice).toMatch(/not double-counted/i);
 });
 it('groups confirmed sales and purchase discounts by party and reverses returns',()=>{
  const documents=[
   {...doc('sale','u','sale'),lines:[{variantId:'v',quantity:2,price:100,discount:10}]},
   {...doc('sale-return','u','sale_return','sale'),lines:[{variantId:'v',quantity:1,price:100,discount:5}]},
   {...doc('purchase','u','purchase'),party_id:'p',lines:[{variantId:'v',quantity:3,price:80,discount:8}]},
   {...doc('purchase-return','u','purchase_return','purchase'),party_id:'p',lines:[{variantId:'v',quantity:1,price:80,discount:2}]},
   {...doc('no-discount','u','sale'),lines:[{variantId:'v',quantity:1,price:100,discount:0}]},
  ];
  const result=buildBusinessReport({...s,documents},{...f,view:'discounts'},documents);
  expect(result.rows).toEqual([
   {'Party Name':'Customer','Total Sales Discount':'5.00','Total Purchase Discount':'0.00'},
   {'Party Name':'Supplier','Total Sales Discount':'0.00','Total Purchase Discount':'6.00'},
  ]);
  expect(reportSummary(result.rows,'discounts')).toEqual({'Total Sales Discount':'5.00','Total Purchase Discount':'6.00'});
  expect(result.notice).toMatch(/grouped by party/i);
 });
 it('keeps separate parties with identical names in the discount report',()=>{
  const documents=[{...doc('sale-customer','u'),lines:[{discount:10}]},{...doc('sale-supplier','u'),party_id:'p',lines:[{discount:7}]}];
  const parties=s.parties.map(p=>p.id==='p'?{...p,name:'Customer'}:p);
  const result=buildBusinessReport({...s,parties,documents},{...f,view:'discounts'},documents);
  expect(result.rows).toEqual([
   {'Party Name':'Customer','Total Sales Discount':'10.00','Total Purchase Discount':'0.00'},
   {'Party Name':'Customer','Total Sales Discount':'7.00','Total Purchase Discount':'0.00'},
  ]);
 });

 it('orders same-day opening balances before stock movements and invoice lines',()=>{
  const data={...s,documents:[doc('sale','u','sale',null,'200')],movements:[movement('opening','2026-01-20','5'),movement('same-day-stock','2026-02-02','1')]};
  const lines=[{id:'sale',kind:'sale',document_date:'2026-02-02',branch_id:'br',lines:[{variantId:'v',quantity:1,price:100,discount:0}]}];
  const result=buildBusinessReport(data,{...f,view:'itemdetail',account:'v'},lines);
  expect(result.rows.map(r=>r.Activity)).toEqual(['Opening balance','Stock movement','Invoice line']);
 });
 it('provides SKU-level item detail with stock movement and confirmed invoice lines',()=>{
  const data={...s,documents:[doc('sale','u','sale',null,'200')],movements:[movement('opening','2026-01-20','5'),movement('sold','2026-02-02','-2')]};
  const lines=[{id:'sale',kind:'sale',document_date:'2026-02-02',branch_id:'br',lines:[{variantId:'v',quantity:2,price:100,discount:10}]}];
  const result=buildBusinessReport(data,{...f,view:'itemdetail',account:'v'},lines);
  expect(result.rows).toEqual(expect.arrayContaining([
   expect.objectContaining({Activity:'Stock movement',Type:'Stock Out',Quantity:'2.000','Balance after':'3.000'}),
   expect.objectContaining({Activity:'Invoice line',Type:'Sale',Quantity:'2.000','Unit price':'100.00',Discount:'10.00','Line total':'190.00'}),
  ]));
  expect(reportSummary(result.rows,'itemdetail')).toEqual({'Stock received':'0.000','Stock issued':'2.000','Net stock movement':'-2.000'});
  expect(buildBusinessReport(data,{...f,view:'itemdetail',account:'all'},lines).rows).toHaveLength(0);
 });
 it('counts a split expense voucher once in the overall transaction total',()=>{const journals=[{...jr('rent-line','expense_rent','40','0'),source_id:'voucher-split',source_type:'voucher'},{...jr('salary-line','expense_salaries','60','0'),source_id:'voucher-split',source_type:'voucher'}];const documents=[doc('sale','u','sale',null,'100')];const result=buildBusinessReport({...s,journals,documents},{...f,view:'income_expense'});expect(reportSummary(result.rows,'income_expense')).toEqual({'Total income':'100.00','Total expenses':'100.00','Net operating result':'0.00','Transactions':'2'});expect(result.rows.every(row=>!Object.keys(row).includes('__transactionKeys'))).toBe(true);});
 it('summarizes income and expenses by category with distinct transaction counts',()=>{
  const journals=[jr('rent-1','expense_rent','50','0'),jr('rent-2','expense_rent','25','0'),jr('salary-1','expense_salaries','100','0'),{...jr('commission','income_commission','0','30'),source_type:'voucher'}];
  const documents=[doc('sale-1','u','sale',null,'200'),doc('sale-return','u','sale_return','sale-1','20')];
  const result=buildBusinessReport({...s,journals,documents},{...f,view:'income_expense'});
  expect(result.rows).toEqual([
   {Category:'Rent expense',Type:'Expense',Amount:'75.00','Transaction count':'2'},
   {Category:'Salaries',Type:'Expense',Amount:'100.00','Transaction count':'1'},
   {Category:'Commission income',Type:'Income',Amount:'30.00','Transaction count':'1'},
   {Category:'Sales',Type:'Income',Amount:'180.00','Transaction count':'2'},
  ]);
  expect(reportSummary(result.rows,'income_expense')).toEqual({'Total income':'210.00','Total expenses':'175.00','Net operating result':'35.00','Transactions':'6'});
 });
 it('dedicated return reports isolate confirmed sales returns and purchase returns',()=>{
  const documents=[
   doc('sale','u','sale',null,'100'),
   doc('sale-return','u','sale_return','sale','20'),
   doc('purchase','u','purchase',null,'80'),
   doc('purchase-return','u','purchase_return','purchase','15'),
  ];
  const sales=buildBusinessReport({...s,documents},{...f,view:'sales_returns'});
  const purchases=buildBusinessReport({...s,documents},{...f,view:'purchase_returns'});
  expect(sales.rows.map(row=>row.Reference)).toEqual(['sale-return']);
  expect(sales.rows[0]).toMatchObject({Kind:'sale_return',Total:'-20.00'});
  expect(purchases.rows.map(row=>row.Reference)).toEqual(['purchase-return']);
  expect(purchases.rows[0]).toMatchObject({Kind:'purchase_return',Total:'-15.00'});
 });

});
