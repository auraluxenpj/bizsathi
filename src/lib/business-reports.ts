import {z} from 'zod';
import Decimal from 'decimal.js';
import {snapshotSchema,buildReport,accounts,type ReportInput,type ReportRow} from './accounting';

export const businessSnapshotSchema=snapshotSchema.extend({timezone:z.string(),currency:z.string(),users:z.array(z.object({id:z.string(),name:z.string()})),variants:z.array(z.object({id:z.string(),business_id:z.string(),name:z.string(),sku:z.string(),unit:z.string(),reorder_level:z.string(),is_active:z.boolean()})),movements:z.array(z.object({id:z.string(),business_id:z.string(),branch_id:z.string(),variant_id:z.string(),quantity:z.string(),kind:z.string(),reference:z.string(),reason:z.string(),actor_id:z.string(),created_at:z.string(),movement_date:z.string(),source_id:z.string(),source_type:z.string()}))});
export type BusinessSnapshot=z.infer<typeof businessSnapshotSchema>;
export const reportViews=[['sales','Sales register'],['sales_returns','Sales return report'],['purchase_returns','Purchase return report'],['sizes','Size-wise sales'],['costing','Costing readiness audit'],['purchases','Purchases'],['valuation','Inventory valuation'],['stock_quantity','Stock Quantity Report'],['stock','Stock movement'],['lowstock','Low stock'],['customer','Customer ledger'],['supplier','Supplier ledger'],['receivables','Receivables'],['payables','Payables'],['expenses','Expenses'],['cashbook','Cash and bank'],['trial','Trial balance'],['profit','Profit and loss'],['balance','Balance sheet'],['cashflow','Cash flow'],['vat','Tax summaries'],['staff','Staff report'],['daybook','Day book'],['cash','Cash in hand statement'],['bank','Bank & wallet statement'],['ledger','General ledger'],['accounts','Posting accounts'],['statement','Party statement'],['outstanding','Outstanding balances'],['discounts','Discount report'],['purchase_tax','Tax purchase report'],['itemdetail','Item detail'],['itemlist','Item List Report'],['income_expense','Income & expense summary']] as const;
export const unavailableReports:Partial<Record<ReportInput['view'],string>>={};
export function supportsUser(view:ReportInput['view']){return !['accounts','trial','stock_quantity','lowstock','valuation','profit','balance','vat','cash','bank','sizes','costing','income_expense','itemdetail','itemlist'].includes(view);}
export function reportContext(f:ReportInput,s:BusinessSnapshot){return{Report:reportViews.find(([id])=>id===f.view)?.[1]??f.view,From:f.from,Through:f.to,'Branch filter':f.branchId?s.branches.find(b=>b.id===f.branchId)?.name??f.branchId:'All authorized branches','Date basis':['valuation','stock_quantity','lowstock','balance','costing','itemlist'].includes(f.view)?'Stock and catalogue balances as at Through; earlier postings retained': ['outstanding','receivables','payables'].includes(f.view)?'Invoices dated From–Through; settlements through end date':'Activity From–Through; earlier postings retained for opening balances','User filter':f.view==='staff'?(f.userId?s.users.find(u=>u.id===f.userId)?.name??f.userId:'Staff member not selected'):supportsUser(f.view)&&f.userId?s.users.find(u=>u.id===f.userId)?.name??f.userId:'All users',Currency:s.currency,Timezone:s.timezone};}
export function paginateRows(rows:ReportRow[],page:number,all:boolean){const actual=Math.min(page,Math.max(1,Math.ceil(rows.length/50)));return{rows:all?rows:rows.slice((actual-1)*50,actual*50),total:rows.length,page:actual};}
export function reportColumns(rows:ReportRow[]){return [...new Set(rows.flatMap(r=>Object.keys(r)))];}
export function exportReportRows(rows:ReportRow[],context:Record<string,string>){const columns=reportColumns(rows);return rows.map(row=>({...context,...Object.fromEntries(columns.map(key=>[key,row[key]??'']))}));}
export function reportSummary(rows:ReportRow[],view:ReportInput['view']):Record<string,string>{
 if(view==='cash')return {};
 if(view==='profit')return {'Net profit':rows.find(r=>r['Line']==='Net profit')?.['Amount']??'0.00'};
 if(view==='staff'){
  const transactions=new Set(rows.map(r=>r['Transaction key']).filter(Boolean)).size;
  return {'Transactions':String(transactions),'Other income received':rows.filter(r=>r['Type']==='Other income received').reduce((n,r)=>n.plus(r['Amount']??0),new Decimal(0)).toFixed(2),'Sales net of returns':rows.filter(r=>['Sales invoice','Sales return'].includes(r['Type'])).reduce((n,r)=>n.plus(r['Amount']??0),new Decimal(0)).toFixed(2),'Purchases net of returns':rows.filter(r=>['Purchase bill','Purchase return'].includes(r['Type'])).reduce((n,r)=>n.plus(r['Amount']??0),new Decimal(0)).toFixed(2),'Payments received':rows.filter(r=>r['Type']==='Payment received').reduce((n,r)=>n.plus(r['Amount']??0),new Decimal(0)).toFixed(2),'Payments paid':rows.filter(r=>r['Type']==='Payment paid').reduce((n,r)=>n.plus(r['Amount']??0),new Decimal(0)).toFixed(2),'Expenses posted':rows.filter(r=>r['Type']==='Expense posted').reduce((n,r)=>n.plus(r['Amount']??0),new Decimal(0)).toFixed(2),'Stock received (qty)':rows.filter(r=>r['Type']==='Stock received').reduce((n,r)=>n.plus(r['Quantity']??0),new Decimal(0)).toFixed(3),'Stock issued (qty)':rows.filter(r=>r['Type']==='Stock issued').reduce((n,r)=>n.plus(r['Quantity']??0),new Decimal(0)).toFixed(3)};
 }
 if(view==='income_expense'){const income=rows.filter(r=>r['Type']==='Income').reduce((n,r)=>n.plus(r['Amount']??0),new Decimal(0));const expense=rows.filter(r=>r['Type']==='Expense').reduce((n,r)=>n.plus(r['Amount']??0),new Decimal(0));const transactionKeys=rows.flatMap(r=>(r as ReportRow & {__transactionKeys?:string[]}).__transactionKeys??[]);const count=transactionKeys.length?new Set(transactionKeys).size:rows.reduce((n,r)=>n+Number(r['Transaction count']??0),0);return {'Total income':income.toFixed(2),'Total expenses':expense.toFixed(2),'Net operating result':income.minus(expense).toFixed(2),'Transactions':String(count)};}
 if(view==='discounts'){const sales=rows.reduce((n,r)=>n.plus(r['Total Sales Discount']??0),new Decimal(0));const purchases=rows.reduce((n,r)=>n.plus(r['Total Purchase Discount']??0),new Decimal(0));return {'Total Sales Discount':sales.toFixed(2),'Total Purchase Discount':purchases.toFixed(2)};}
 if(view==='stock_quantity'){
  const sum=(key:string)=>rows.reduce((n,r)=>n.plus(r[key]&&r[key]!=='--'?r[key]:0),new Decimal(0));
  return {'Opening Stock total':sum('Opening Stock').toFixed(3),'Quantity In total':sum('Quantity In').toFixed(3),'Quantity Out total':sum('Quantity Out').toFixed(3),'Closing Quantity total':sum('Closing Quantity').toFixed(3)};
 }
 if(view==='itemdetail'){const movements=rows.filter(r=>r['Activity']==='Stock movement');const incoming=movements.filter(r=>r['Type']==='Stock In').reduce((n,r)=>n.plus(r['Quantity']??0),new Decimal(0));const outgoing=movements.filter(r=>r['Type']==='Stock Out').reduce((n,r)=>n.plus(r['Quantity']??0),new Decimal(0));return {'Stock received':incoming.toFixed(3),'Stock issued':outgoing.toFixed(3),'Net stock movement':incoming.minus(outgoing).toFixed(3)};}
 if(view==='itemlist'){const quantity=rows.reduce((n,r)=>n.plus(r['On hand']??0),new Decimal(0));const summary:Record<string,string>={'Items listed':String(rows.length),'Total stock on hand':quantity.toFixed(3)};if(rows.length&&'Inventory value' in rows[0]!)summary['Verified inventory value']=rows.reduce((n,r)=>n.plus(r['Inventory value']??0),new Decimal(0)).toFixed(2);return summary;}

 if((view==='customer'||view==='supplier')&&rows.length){
  const openingRow=rows.find(r=>r['Source type']==='opening');
  const opening=new Decimal(openingRow?.['Running signed']??0);
  const periodRows=rows.filter(r=>r['Source type']!=='opening'&&r['Type']!=='TOTAL');
  const debit=periodRows.reduce((sum,r)=>sum.plus(r['Debit']??0),new Decimal(0));
  const credit=periodRows.reduce((sum,r)=>sum.plus(r['Credit']??0),new Decimal(0));
  const closing=periodRows.length?new Decimal(periodRows[periodRows.length-1]?.['Running signed']??0):opening;
  if(view==='customer'){
   return {
    [opening.gte(0)?'Opening customer due':'Opening customer credit']:opening.abs().toFixed(2),
    'Customer bills & adjustments':debit.toFixed(2),
    'Receipts & credits':credit.toFixed(2),
    [closing.gte(0)?'Customer owes business':'Business owes customer']:closing.abs().toFixed(2),
   };
  }
  return {
   [opening.lte(0)?'Opening payable to supplier':'Opening supplier advance']:opening.abs().toFixed(2),
   'Supplier bills & credits':credit.toFixed(2),
   'Payments & returns':debit.toFixed(2),
   [closing.lte(0)?'Business owes supplier':'Supplier advance / credit']:closing.abs().toFixed(2),
  };
 }
 const columns:Partial<Record<ReportInput['view'],string[]>>={stock_quantity:['Opening Stock','Quantity In','Quantity Out','Closing Quantity'],sales:['Net','Tax','Total'],sales_returns:['Net','Tax','Total'],purchases:['Net','Tax','Total'],purchase_returns:['Net','Tax','Total'],discounts:['Discount amount'],purchase_tax:['Tax'],income_expense:['Amount'],itemdetail:['Quantity'],outstanding:['Outstanding / credit'],receivables:['Outstanding / credit'],payables:['Outstanding / credit'],expenses:['Net'],stock:['Quantity'],staff:['Amount','Money in','Money out','Quantity'],sizes:['Net Qty'],costing:['On hand','Reference amount at catalogue prices (not valuation)'],valuation:['Inventory value'],daybook:['Money in','Money out'],cash:['In','Out'],bank:['In','Out'],ledger:['Debit','Credit'],statement:['Debit','Credit'],customer:['Debit','Credit'],supplier:['Debit','Credit'],cashbook:['Debit','Credit'],cashflow:['Debit','Credit'],trial:['Debit','Credit'],accounts:['Debit','Credit'],vat:['Debit','Credit']};
 if(view==='stock'){
  const total=(direction:string)=>rows.filter(r=>r['Direction']===direction).reduce((n,r)=>n.plus(r['Quantity']||0),new Decimal(0)).toFixed(3);
  return {'Stock In total':total('Stock In'),'Stock Out total':total('Stock Out')};
 }
 return Object.fromEntries((columns[view]??[]).map(col=>[`${col} total`,rows.filter(r=>r['Type']!=='TOTAL').reduce((n,r)=>n.plus(r[col]||0),new Decimal(0)).toFixed(col==='Quantity'||col.includes('Qty')?3:2)]));
}
export type DocLines={id:string;kind:string;document_date:string;branch_id?:string;lines:unknown}[];
export type InventoryCostEventSnapshot={business_id:string;branch_id:string;variant_id:string;event_type:string;quantity_delta:string;value_delta:string;unit_cost:string|null;valuation_status:'valued'|'unvalued'|'blocked';event_date:string;event_at:string;source_id:string};
export function reconcileInventoryCost(s:BusinessSnapshot,f:ReportInput,costEvents:InventoryCostEventSnapshot[]){
 const positions=new Map<string,{branchId:string;variantId:string;quantity:Decimal;value:Decimal;status:string}>();
 for(const e of costEvents.filter(e=>e.business_id===f.businessId&&e.event_date<=f.to&&(!f.branchId||e.branch_id===f.branchId))){
  const key=e.branch_id+':'+e.variant_id;
  const current=positions.get(key)??{branchId:e.branch_id,variantId:e.variant_id,quantity:new Decimal(0),value:new Decimal(0),status:'valued'};
  current.quantity=current.quantity.plus(e.quantity_delta);current.value=current.value.plus(e.value_delta);
  if(e.valuation_status!=='valued')current.status=e.valuation_status;
  positions.set(key,current);
 }
 const stock=new Map<string,Decimal>();
 for(const m of s.movements.filter(m=>m.business_id===f.businessId&&(!f.branchId||m.branch_id===f.branchId)&&m.movement_date<=f.to)){
  const key=m.branch_id+':'+m.variant_id;stock.set(key,(stock.get(key)??new Decimal(0)).plus(m.quantity));
 }
 const keys=new Set([...stock.keys(),...positions.keys()]);
 let mismatches=0,unvalued=0;
 const branchNames=new Map(s.branches.map(b=>[b.id,b.name]));
 const variants=new Map(s.variants.filter(v=>v.business_id===f.businessId).map(v=>[v.id,v]));
 const rows:ReportRow[]=[];const values=new Map<string,string>();
 for(const key of keys){
  const p=positions.get(key),quantity=stock.get(key)??new Decimal(0);
  if(!p){if(!quantity.isZero())mismatches++;continue;}
  if(!p.quantity.eq(quantity)){mismatches++;continue;}
  if(p.status!=='valued'||p.value.lt(0)||(p.quantity.isZero()&&!p.value.isZero())||p.quantity.lt(0)){unvalued++;continue;}
  if(p.quantity.lte(0))continue;
  values.set(key,p.value.toFixed(2));
  const v=variants.get(p.variantId);
  rows.push({'Branch':branchNames.get(p.branchId)??p.branchId,'Product':v?.name??'Unknown product','SKU':v?.sku??p.variantId,'On hand':p.quantity.toFixed(3),'Average unit cost':p.value.div(p.quantity).toFixed(4),'Inventory value':p.value.toFixed(2),'Valuation status':'Valued'});
 }
 rows.sort((a,b)=>String(a.Branch).localeCompare(String(b.Branch))||String(a.Product).localeCompare(String(b.Product))||String(a.SKU).localeCompare(String(b.SKU)));
 return {rows,mismatches,unvalued,values};
}

type L={variantId:string;quantity:number;price:number;discount:number};
const readL=(v:unknown):L[]=>Array.isArray(v)?v.flatMap(x=>x&&typeof x==='object'&&typeof (x as L).variantId==='string'?[{variantId:(x as L).variantId,quantity:Number((x as L).quantity)||0,price:Number((x as L).price)||0,discount:Number((x as L).discount)||0}]:[]):[];
/** @deprecated This legacy estimate uses purchase bills/latest prices, not receipt-based moving-average cost. Never use it for financial reports. */
export function costOfGoods(docs:DocLines,fallback:Map<string,Decimal>=new Map()){
 const buys=docs.filter(d=>d.kind==='purchase').flatMap(d=>readL(d.lines).filter(l=>l.quantity>0).map(l=>({v:l.variantId,date:d.document_date,cost:new Decimal(l.price).times(l.quantity).minus(l.discount).div(l.quantity)}))).sort((a,b)=>a.date.localeCompare(b.date));
 const last=(v:string,date:string)=>{let c:Decimal|null=null;for(const b of buys){if(b.v===v&&b.date<=date)c=b.cost;}return c;};
 const byDoc=new Map<string,{cost:Decimal;missing:number}>();
 for(const d of docs.filter(d=>d.kind==='sale'||d.kind==='sale_return')){let cost=new Decimal(0),missing=0;for(const l of readL(d.lines)){const c=last(l.variantId,d.document_date)??fallback.get(l.variantId)??null;if(c)cost=cost.plus(c.times(l.quantity));else missing++;}byDoc.set(d.id,{cost:d.kind==='sale_return'?cost.neg():cost,missing});}
 return byDoc;
}
export type SyncedItemCost={purchasePrice:Decimal;sellingPrice:Decimal};
export type ItemListVariant={id:string;business_id:string;name:string;sku:string;barcode:string|null;unit:string;selling_price:string;mrp:string;wholesale_price:string;reorder_level:string;is_active:boolean;category:string|null;purchase_price?:string};
export function buildBusinessReport(s:BusinessSnapshot,f:ReportInput,docLines:DocLines[]=[],itemCosts:Map<string,SyncedItemCost>=new Map(),canViewCosts=false,costEvents:InventoryCostEventSnapshot[]=[],catalogueVariants:ItemListVariant[]=[]){
 const actor=(id:string|undefined)=>s.users.find(u=>u.id===id)?.name??id??'Unattributed';
 const inScope=(r:{business_id:string;branch_id:string})=>r.business_id===f.businessId&&(!f.branchId||r.branch_id===f.branchId);
 const D=(v:Decimal.Value)=>new Decimal(v).toFixed(2);const done=(rows:ReportRow[],notice:string,summary?:Record<string,string>)=>({rows,totals:{debit:'0.00',credit:'0.00',difference:'0.00'},evidence:[],hasRecords:rows.length>0,notice,...(summary?{summary}:{})});
 if(unavailableReports[f.view])return done([],unavailableReports[f.view]!);
 const stockRows=()=>{const bal=new Map<string,Decimal>();for(const m of s.movements.filter(m=>inScope(m)&&m.movement_date<=f.to))bal.set(m.branch_id+':'+m.variant_id,(bal.get(m.branch_id+':'+m.variant_id)??new Decimal(0)).plus(m.quantity));return s.variants.filter(v=>v.business_id===f.businessId&&v.is_active).map(v=>{const q=[...bal].filter(([key])=>key.endsWith(':'+v.id)).reduce((sum,[,value])=>sum.plus(value),new Decimal(0));return {Product:v.name,SKU:v.sku,'In stock':q.toFixed(3),Unit:v.unit,'Low stock level':new Decimal(v.reorder_level).toFixed(3),Status:q.lte(v.reorder_level)?'LOW STOCK':'OK'};});};
 if(f.view==='itemlist'){
  const reconciliation=reconcileInventoryCost(s,f,costEvents);const valueVerified=reconciliation.mismatches===0&&reconciliation.unvalued===0;
  const branchRows=s.branches.filter(b=>!f.branchId||b.id===f.branchId);const quantities=new Map<string,Decimal>();
  for(const movement of s.movements.filter(m=>inScope(m)&&m.movement_date<=f.to)){const key=movement.branch_id+':'+movement.variant_id;quantities.set(key,(quantities.get(key)??new Decimal(0)).plus(movement.quantity));}
  const rows:ReportRow[]=[];
  for(const variant of catalogueVariants.filter(v=>v.business_id===f.businessId))for(const branch of branchRows){
   const key=branch.id+':'+variant.id;const quantity=quantities.get(key)??new Decimal(0);const reorder=new Decimal(variant.reorder_level||0);
   const status=quantity.lte(0)?'OUT OF STOCK':reorder.gt(0)&&quantity.lte(reorder)?'LOW STOCK':'IN STOCK';
   if(f.category&&f.category!=='all'&&(variant.category??'Uncategorised').toLocaleLowerCase()!==f.category.toLocaleLowerCase())continue;
   if(f.stockStatus==='in_stock'&&quantity.lte(0)||f.stockStatus==='out_of_stock'&&quantity.gt(0)||f.stockStatus==='low_stock'&&status!=='LOW STOCK')continue;
   const row:ReportRow={Product:variant.name,Category:variant.category??'Uncategorised',SKU:variant.sku,Barcode:variant.barcode??'',Unit:variant.unit,Branch:branch.name,'On hand':quantity.toFixed(3),'Reorder level':reorder.toFixed(3),'Stock status':status,'Selling price':D(variant.selling_price),MRP:D(variant.mrp),'Wholesale price':D(variant.wholesale_price),'Catalogue status':variant.is_active?'Active':'Inactive'};
   if(canViewCosts&&variant.purchase_price!==undefined)row['Purchase price']=D(variant.purchase_price);
   if(valueVerified)row['Inventory value']=reconciliation.values.get(key)??'0.00';
   rows.push(row);
  }
  rows.sort((a,b)=>String(a.Category).localeCompare(String(b.Category))||String(a.Product).localeCompare(String(b.Product))||String(a.SKU).localeCompare(String(b.SKU))||String(a.Branch).localeCompare(String(b.Branch)));
  const notice=valueVerified?`Catalogue and stock balances as at ${f.to}. Inventory value is included because every branch/SKU quantity reconciles to the approved cost ledger.`:`Catalogue and stock balances as at ${f.to}. Inventory value is hidden because the cost ledger does not fully reconcile to stock quantity (mismatches: ${reconciliation.mismatches}; unvalued or blocked positions: ${reconciliation.unvalued}).`;
  return done(rows,notice);
 }
 if(f.view==='valuation'){
  const reconciliation=reconcileInventoryCost(s,f,costEvents);
  if(reconciliation.mismatches||reconciliation.unvalued)return done([], `Inventory valuation is withheld for ${f.to}. Quantity/cost mismatches: ${reconciliation.mismatches}; unvalued or blocked positions: ${reconciliation.unvalued}. No estimated value is reported.`);
  if(!reconciliation.rows.length)return done([],`No stock on hand to value as at ${f.to}; the cost ledger reconciles to the quantity ledger.`);
  return done(reconciliation.rows,`Verified moving weighted-average inventory valuation as at ${f.to}. Quantities reconcile to the stock ledger and every included position has approved cost evidence. This is inventory carrying value, not selling-price value.`);
 }
 if(f.view==='sizes'){
  const totals=new Map<string,{product:string;sku:string;size:string;sold:Decimal;returned:Decimal}>();
  const docsById=new Map(s.documents.map(d=>[d.id,d]));
  for(const doc of docLines){
   if(!['sale','sale_return'].includes(doc.kind)||doc.document_date<f.from||doc.document_date>f.to)continue;
   const parent=docsById.get(doc.id);if(!parent||!inScope(parent))continue;
   for(const line of Array.isArray(doc.lines)?doc.lines:[]){
    if(!line||typeof line!=='object')continue;
    const row=line as {variantId?:string;sku?:string;name?:string;sizeBreakdown?:{size?:string;quantity?:number}[]};
    if(!row.variantId||!Array.isArray(row.sizeBreakdown))continue;
    for(const allocation of row.sizeBreakdown){
     const size=String(allocation.size??'').trim();const qty=new Decimal(allocation.quantity??0);
     if(!size||!qty.gt(0))continue;
     const key=`${row.variantId}:${size.toLowerCase()}`;
     if(!totals.has(key))totals.set(key,{product:row.productName??row.name??row.sku??row.variantId,sku:row.sku??'',size,sold:new Decimal(0),returned:new Decimal(0)});
     const entry=totals.get(key)!;
     if(doc.kind==='sale')entry.sold=entry.sold.plus(qty);else entry.returned=entry.returned.plus(qty);
    }
   }
  }
  const rows=[...totals.values()].map(v=>({Product:v.product,SKU:v.sku,Size:v.size,'Sold Qty':v.sold.toFixed(3),'Returned Qty':v.returned.toFixed(3),'Net Qty':v.sold.minus(v.returned).toFixed(3)})).sort((a,b)=>a.Product.localeCompare(b.Product)||a.SKU.localeCompare(b.SKU)||a.Size.localeCompare(b.Size));
  return done(rows,'Confirmed sales and returns only. Size quantities are recorded on invoice lines; inventory remains tracked at aggregate SKU level.');
 }
 if(f.view==='costing'){
  const branchNames=new Map(s.branches.map(b=>[b.id,b.name]));
  const variants=new Map(s.variants.filter(v=>v.business_id===f.businessId).map(v=>[v.id,v]));
  const buckets=new Map<string,{branchId:string;variantId:string;quantity:Decimal;movements:number;manual:number;commerce:number;lastMovement:string}>();
  for(const m of s.movements.filter(m=>inScope(m)&&m.movement_date<=f.to)){
   const key=m.branch_id+':'+m.variant_id;let item=buckets.get(key);
   if(!item){item={branchId:m.branch_id,variantId:m.variant_id,quantity:new Decimal(0),movements:0,manual:0,commerce:0,lastMovement:m.movement_date};buckets.set(key,item);}
   item.quantity=item.quantity.plus(m.quantity);item.movements++;if(m.source_type==='stock')item.manual++;else item.commerce++;if(m.movement_date>item.lastMovement)item.lastMovement=m.movement_date;
  }
  const sourceCounts=new Map<string,{purchases:number;receipts:number;sales:number;returns:number}>();
  for(const d of docLines.filter(d=>d.document_date<=f.to))for(const line of readL(d.lines)){const key=(d.branch_id??'')+':'+line.variantId;const old=sourceCounts.get(key)??{purchases:0,receipts:0,sales:0,returns:0};if(d.kind==='purchase')old.purchases++;if(d.kind==='goods_receipt')old.receipts++;if(d.kind==='sale')old.sales++;if(d.kind==='sale_return'||d.kind==='purchase_return')old.returns++;sourceCounts.set(key,old);}
  const rows:ReportRow[]=[...buckets.values()].filter(v=>v.quantity.gt(0)||v.movements>0).map(v=>{
   const product=variants.get(v.variantId);
   const docs=sourceCounts.get(v.branchId+':'+v.variantId)??sourceCounts.get(':'+v.variantId)??{purchases:0,receipts:0,sales:0,returns:0};
   const cost=itemCosts.get(v.variantId);
   const costFields:ReportRow=canViewCosts?{
    'Catalogue purchase price (reference only)':cost?cost.purchasePrice.toFixed(2):'Missing',
    'Reference amount at catalogue prices (not valuation)':cost&&cost.purchasePrice.gt(0)?v.quantity.times(cost.purchasePrice).toFixed(2):'',
    'Reference check':!cost?'Missing catalogue purchase price':cost.purchasePrice.gt(cost.sellingPrice)?'Review: catalogue price exceeds selling price':'Catalogue price only · not verified opening cost'
   }:{};
   return {'Branch':branchNames.get(v.branchId)??v.branchId,'Product':product?.name??'Unknown product','SKU':product?.sku??v.variantId,'On hand':v.quantity.toFixed(3),'Stock movements':String(v.movements),'Manual stock entries':String(v.manual),'Commerce movements':String(v.commerce),'Purchase lines':String(docs.purchases),'Goods receipt lines':String(docs.receipts),'Sale lines':String(docs.sales),'Return lines':String(docs.returns),...costFields,'Cost status':!canViewCosts?'Cost details restricted':v.quantity.gt(0)?(cost?'Catalogue price exists; opening cost unverified':'Catalogue price missing; opening cost unverified'):'No stock remaining','Last stock movement':v.lastMovement};
  }).sort((a,b)=>String(a.Branch).localeCompare(String(b.Branch))||String(a.Product).localeCompare(String(b.Product))||String(a.SKU).localeCompare(String(b.SKU)));
  const active=[...buckets.values()].filter(v=>v.quantity.gt(0));
  const withActivity=buckets.size;
  const movementTotal=[...buckets.values()].reduce((n,v)=>n+v.movements,0);
  const saleLines=[...sourceCounts.values()].reduce((n,v)=>n+v.sales,0);
  const receiptLines=[...sourceCounts.values()].reduce((n,v)=>n+v.receipts,0);
  const purchaseLines=[...sourceCounts.values()].reduce((n,v)=>n+v.purchases,0);
  const cataloguePriced=active.filter(v=>{const c=itemCosts.get(v.variantId);return !!c&&c.purchasePrice.gt(0);});
  const missing=active.length-cataloguePriced.length;
  const aboveSelling=cataloguePriced.filter(v=>{const c=itemCosts.get(v.variantId)!;return c.purchasePrice.gt(c.sellingPrice);}).length;
  const catalogueReferenceAmount=cataloguePriced.reduce((sum,v)=>sum.plus(v.quantity.times(itemCosts.get(v.variantId)!.purchasePrice)),new Decimal(0));
  const base=`Read-only costing readiness audit through ${f.to}. ${active.length} branch/SKU positions currently have stock; ${withActivity} positions have movement history; ${movementTotal} stock movements reviewed. Purchase lines: ${purchaseLines}; goods receipt lines: ${receiptLines}; sale lines: ${saleLines}. No stock or accounting records are changed.`;
  if(!canViewCosts)return done(rows,`${base} Purchase cost details are restricted to members with purchase-price permission.`);
  return done(rows,`${base} Catalogue purchase prices exist for ${cataloguePriced.length} stocked positions; ${missing} are missing a catalogue price and ${aboveSelling} catalogue prices exceed selling price and need review. Reference amount at catalogue prices (NOT inventory valuation): ${s.currency} ${catalogueReferenceAmount.toFixed(2)}. This catalogue comparison is not an approved opening cost and is not used for valuation; see the Inventory valuation report for approved cost-ledger values.`);
 }
 const J=s.journals.filter(j=>inScope(j));const accBal=(test:(c:string)=>boolean,to=f.to)=>J.filter(j=>test(j.account_code)&&j.entry_date<=to).reduce((n,j)=>n.plus(j.debit).minus(j.credit),new Decimal(0));
 const docsIn=s.documents.filter(d=>inScope(d)&&d.status==='confirmed'&&d.document_date>=f.from&&d.document_date<=f.to);
 if(f.view==='stock_quantity'){
  const branches=s.branches.filter(b=>!f.branchId||b.id===f.branchId);
  const variants=s.variants.filter(v=>v.business_id===f.businessId&&v.is_active);
  const rows:ReportRow[]=[];
  for(const branch of branches)for(const variant of variants){
   const relevant=s.movements.filter(m=>inScope(m)&&m.branch_id===branch.id&&m.variant_id===variant.id&&m.movement_date<=f.to);
   const opening=relevant.filter(m=>m.movement_date<f.from).reduce((n,m)=>n.plus(m.quantity),new Decimal(0));
   const period=relevant.filter(m=>m.movement_date>=f.from);
   const incoming=period.filter(m=>new Decimal(m.quantity).gt(0)).reduce((n,m)=>n.plus(m.quantity),new Decimal(0));
   const outgoing=period.filter(m=>new Decimal(m.quantity).lt(0)).reduce((n,m)=>n.plus(new Decimal(m.quantity).abs()),new Decimal(0));
   const closing=opening.plus(incoming).minus(outgoing);
   rows.push({'Item Name':variant.name,SKU:variant.sku,Branch:branch.name,'Opening Stock':opening.toFixed(3),'Quantity In':incoming.isZero()?'--':incoming.toFixed(3),'Quantity Out':outgoing.isZero()?'--':outgoing.toFixed(3),'Closing Quantity':closing.toFixed(3),Unit:variant.unit});
  }
  rows.sort((a,b)=>String(a['Item Name']).localeCompare(String(b['Item Name']))||String(a.Branch).localeCompare(String(b.Branch))||String(a.SKU).localeCompare(String(b.SKU)));
  return done(rows,`Opening stock before ${f.from}; confirmed stock-ledger movements from ${f.from} through ${f.to}. Closing quantity reconciles as opening + quantity in − quantity out. Branch scope: ${f.branchId?'selected branch':'all authorized branches'}.`);
 }
 if(f.view==='itemdetail'){
  const variant=s.variants.find(v=>v.business_id===f.businessId&&v.id===f.account);
  if(!variant)return done([],'Select a product / SKU to view its item detail.');
  const scopedMovements=s.movements.filter(m=>inScope(m)&&m.variant_id===variant.id&&m.movement_date<=f.to).sort((a,b)=>a.movement_date.localeCompare(b.movement_date)||a.created_at.localeCompare(b.created_at)||a.id.localeCompare(b.id));
  const balances=new Map<string,Decimal>();
  for(const m of scopedMovements.filter(m=>m.movement_date<f.from))balances.set(m.branch_id,(balances.get(m.branch_id)??new Decimal(0)).plus(m.quantity));
  const openingRows:ReportRow[]=[...balances.entries()].map(([branchId,quantity])=>({Date:f.from,Activity:'Opening balance',Branch:s.branches.find(b=>b.id===branchId)?.name??branchId,Type:'Opening balance',Reference:'Opening stock','Quantity':'','Balance after':quantity.toFixed(3)}));
  const movementRows:ReportRow[]=scopedMovements.filter(m=>m.movement_date>=f.from&&(!f.userId||m.actor_id===f.userId)).map(m=>{
   const change=new Decimal(m.quantity);const balance=(balances.get(m.branch_id)??new Decimal(0)).plus(change);balances.set(m.branch_id,balance);
   return {Date:m.movement_date,Activity:'Stock movement',Branch:s.branches.find(b=>b.id===m.branch_id)?.name??m.branch_id,Type:change.gte(0)?'Stock In':'Stock Out',Direction:change.gte(0)?'Stock In':'Stock Out',Reference:m.reference,Quantity:change.abs().toFixed(3),'Balance after':balance.toFixed(3),Reason:m.reason,'Posted by':actor(m.actor_id),'Source type':m.source_type,'Source ID':m.source_id,'Movement ID':m.id};
  });
  const transactionRows:ReportRow[]=[];
  const docsById=new Map(docsIn.filter(d=>!f.userId||d.actor_id===f.userId).map(d=>[d.id,d]));
  for(const doc of docLines){
   const parent=docsById.get(doc.id);if(!parent||doc.document_date<f.from||!['sale','sale_return','purchase','purchase_return'].includes(doc.kind))continue;
   for(const line of readL(doc.lines).filter(line=>line.variantId===variant.id)){
    const sign=doc.kind.endsWith('_return')?-1:1;const gross=new Decimal(line.quantity).times(line.price);const discount=new Decimal(line.discount);
    const label=doc.kind==='sale'?'Sale':doc.kind==='sale_return'?'Sales return':doc.kind==='purchase'?'Purchase':'Purchase return';
    transactionRows.push({Date:doc.document_date,Activity:'Invoice line',Branch:s.branches.find(b=>b.id===parent.branch_id)?.name??parent.branch_id,Type:label,Reference:parent.reference,Party:s.parties.find(p=>p.id===parent.party_id)?.name??'Walk-in / unassigned',Quantity:new Decimal(line.quantity).abs().toFixed(3),'Unit price':D(line.price),'Discount':D(discount),'Line total':D(gross.minus(discount).times(sign)),'Posted by':actor(parent.actor_id),'Source type':'document','Source ID':parent.id,'Document ID':parent.id});
   }
  }
  const activityPriority:Record<string,number>={'Opening balance':0,'Stock movement':1,'Invoice line':2};
  const rows=[...openingRows,...movementRows,...transactionRows].sort((a,b)=>String(a.Date).localeCompare(String(b.Date))||(activityPriority[String(a.Activity)]??99)-(activityPriority[String(b.Activity)]??99)||String(a.Reference).localeCompare(String(b.Reference))||String(a.Branch).localeCompare(String(b.Branch)));
  return done(rows,`Item detail for ${variant.name} · SKU ${variant.sku}. Stock movement balances include opening movements before the selected period; invoice lines include confirmed sales, purchases and returns. Unit costs are not exposed in this report.`);
 }
 if(f.view==='income_expense'){
  const grouped=new Map<string,{type:'Income'|'Expense';amount:Decimal;ids:Set<string>}>();
  const add=(key:string,type:'Income'|'Expense',amount:Decimal,id:string)=>{const current=grouped.get(key)??{type,amount:new Decimal(0),ids:new Set<string>()};current.amount=current.amount.plus(amount);current.ids.add(id);grouped.set(key,current);};
  for(const d of docsIn.filter(d=>(d.kind==='sale'||d.kind==='sale_return')&&(!f.userId||d.actor_id===f.userId))){const sign=d.kind==='sale_return'?-1:1;add('Sales', 'Income',new Decimal(d.subtotal).times(sign),'document:'+d.id);}
  const incomeLabels=new Map(accounts.filter(([code])=>code.startsWith('income_')).map(([code,label])=>[code,label]));
  for(const j of J.filter(j=>j.entry_date>=f.from&&j.entry_date<=f.to&&j.account_code.startsWith('income_')&&(!f.userId||j.actor_id===f.userId))){const label=incomeLabels.get(j.account_code)??j.account_code;add(label,'Income',new Decimal(j.credit).minus(j.debit),j.source_type+':'+j.source_id);}
  const expenseLabels=new Map(accounts.filter(([code])=>code.startsWith('expense_')).map(([code,label])=>[code,label]));
  for(const j of J.filter(j=>j.entry_date>=f.from&&j.entry_date<=f.to&&j.account_code.startsWith('expense_')&&(!f.userId||j.actor_id===f.userId))){const label=expenseLabels.get(j.account_code)??j.account_code;add(label,'Expense',new Decimal(j.debit).minus(j.credit),j.source_type+':'+j.source_id);}
  const rows:ReportRow[]=[...grouped.entries()].map(([category,v])=>{const row:ReportRow={Category:category,Type:v.type,Amount:D(v.amount),'Transaction count':String(v.ids.size)};Object.defineProperty(row,'__transactionKeys',{value:[...v.ids],enumerable:false});return row;}).sort((a,b)=>a.Type.localeCompare(b.Type)||a.Category.localeCompare(b.Category));
  return done(rows,'Income includes confirmed sales net of returns (excluding VAT) and explicitly classified other-income vouchers. Expenses are posted expense-account journal entries net of reversals. Transaction counts use distinct source documents / vouchers; ordinary customer receipts and transfers are not treated as income.');
 }
 const net=(a:string,b:string)=>docsIn.filter(d=>d.kind===a).reduce((n,d)=>n.plus(d.total),new Decimal(0)).minus(docsIn.filter(d=>d.kind===b).reduce((n,d)=>n.plus(d.total),new Decimal(0)));
 if(f.view==='purchase_tax'){
  const suppliers=new Map(s.parties.map(p=>[p.id,p.name]));
  const rows:ReportRow[]=docsIn.filter(d=>(d.kind==='purchase'||d.kind==='purchase_return')&&(!f.userId||d.actor_id===f.userId)).map(d=>{
   const sign=d.kind==='purchase_return'?-1:1;
   return {Date:d.document_date,Reference:d.reference,Supplier:suppliers.get(d.party_id??'')??'Unassigned',Net:D(new Decimal(d.subtotal).times(sign)),Tax:D(new Decimal(d.tax).times(sign)),Total:D(new Decimal(d.total).times(sign)),'Source type':'document','Source ID':d.id,'Document ID':d.id};
  });
  return done(rows,'Confirmed supplier purchase bills and linked purchase returns only. Recorded VAT/tax amounts are shown as entered; this is a review report, not a statutory tax filing.');
 }
 if(f.view==='discounts'){
  const parents=new Map(docsIn.map(d=>[d.id,d]));
  const parties=new Map(s.parties.map(p=>[p.id,p.name]));
  const grouped=new Map<string,{partyName:string;sales:Decimal;purchases:Decimal}>();
  for(const doc of docLines){
   const parent=parents.get(doc.id);
   if(!parent||!['sale','purchase','sale_return','purchase_return'].includes(doc.kind)||doc.document_date<f.from||doc.document_date>f.to)continue;
   if(f.userId&&parent.actor_id!==f.userId)continue;
   const sign=doc.kind.endsWith('_return')?-1:1;
   const partyId=parent.party_id??'';
   const partyName=parties.get(partyId)||'Walk-in / unassigned';
   const key=partyId||'unassigned';
   const current=grouped.get(key)??{partyName,sales:new Decimal(0),purchases:new Decimal(0)};
   for(const raw of Array.isArray(doc.lines)?doc.lines:[]){
    if(!raw||typeof raw!=='object')continue;
    const line=raw as {discount?:number};
    const discount=new Decimal(line.discount??0).times(sign);
    if(doc.kind.startsWith('sale'))current.sales=current.sales.plus(discount);
    else current.purchases=current.purchases.plus(discount);
   }
   grouped.set(key,current);
  }
  const rows:ReportRow[]=[...grouped.values()].map(value=>({'Party Name':value.partyName,'Total Sales Discount':D(value.sales),'Total Purchase Discount':D(value.purchases)}))
   .filter(row=>!new Decimal(row['Total Sales Discount']).isZero()||!new Decimal(row['Total Purchase Discount']).isZero())
   .sort((a,b)=>String(a['Party Name']).localeCompare(String(b['Party Name'])));
  return done(rows,'Confirmed invoice-line discounts grouped by party. Sales and purchase returns reverse the original discount. Loyalty redemption is included within the recorded line discount and is not double-counted.');
 }
 if(f.view==='profit'){
  const reconciliation=reconcileInventoryCost(s,f,costEvents);
  if(reconciliation.mismatches||reconciliation.unvalued)return done([], `Profit and loss is withheld. Inventory quantity/cost mismatches: ${reconciliation.mismatches}; unvalued or blocked positions: ${reconciliation.unvalued}. COGS cannot be reported reliably until every stock position is reconciled.`);
  const saleDocuments=docsIn.filter(d=>d.kind==='sale'||d.kind==='sale_return');
  const missingSaleCostEvidence=saleDocuments.some(d=>{
   const movementRows=s.movements.filter(m=>m.business_id===f.businessId&&(!f.branchId||m.branch_id===f.branchId)&&m.source_id===d.id&&m.source_type!=='stock'&&m.movement_date<=f.to);
   const eventType=d.kind==='sale'?'sale':'sales_return';
   return !movementRows.length||movementRows.some(m=>!costEvents.some(e=>e.source_id===m.id&&e.event_type===eventType&&e.valuation_status==='valued'));
  });
  if(missingSaleCostEvidence)return done([], 'Profit and loss is withheld because every confirmed sale and return must have a matching valued cost event.');
  const expenseAccounts=accounts.filter(([code])=>code.startsWith('expense_'));
  const expenseCodes=new Set(expenseAccounts.map(([code])=>code));
  const unknownExpense=J.some(j=>j.entry_date>=f.from&&j.entry_date<=f.to&&j.account_code.startsWith('expense_')&&!expenseCodes.has(j.account_code));
  const incomeAccounts=accounts.filter(([code])=>code.startsWith('income_'));
  const incomeCodes=new Set(incomeAccounts.map(([code])=>code));
  const unknownIncome=J.some(j=>j.entry_date>=f.from&&j.entry_date<=f.to&&j.account_code.startsWith('income_')&&!incomeCodes.has(j.account_code));
  const missingVoucher=s.vouchers.some(v=>!J.some(j=>j.source_type==='voucher'&&j.source_id===v.id));
  if(unknownExpense||unknownIncome||missingVoucher)return done([], 'Profit and loss is withheld because one or more income/expense vouchers are not mapped to a recognised account.');
  const unclassifiedStockCost=costEvents.some(e=>e.business_id===f.businessId&&(!f.branchId||e.branch_id===f.branchId)&&e.event_date>=f.from&&e.event_date<=f.to&&['positive_adjustment','negative_adjustment','website_sale','website_return'].includes(e.event_type));
  if(unclassifiedStockCost)return done([], 'Profit and loss is withheld because stock adjustments or website stock movements in this period do not yet have a validated income/expense classification.');
  const revenue=docsIn.filter(d=>d.kind==='sale').reduce((n,d)=>n.plus(d.subtotal),new Decimal(0))
    .minus(docsIn.filter(d=>d.kind==='sale_return').reduce((n,d)=>n.plus(d.subtotal),new Decimal(0)));
  const cogs=costEvents.filter(e=>e.business_id===f.businessId&&(!f.branchId||e.branch_id===f.branchId)&&e.event_date>=f.from&&e.event_date<=f.to&&['sale','sales_return'].includes(e.event_type))
    .reduce((n,e)=>n.minus(e.value_delta),new Decimal(0));
  const otherIncomeRows=incomeAccounts.map(([code,label])=>({Line:label,Amount:D(J.filter(j=>j.entry_date>=f.from&&j.entry_date<=f.to&&j.account_code===code).reduce((n,j)=>n.plus(j.credit).minus(j.debit),new Decimal(0)))})).filter(row=>!new Decimal(row.Amount).isZero());
  const otherIncome=otherIncomeRows.reduce((n,row)=>n.plus(row.Amount),new Decimal(0));
  const expenses=expenseAccounts.map(([code,label])=>{
    const amount=J.filter(j=>j.entry_date>=f.from&&j.entry_date<=f.to&&j.account_code===code)
      .reduce((n,j)=>n.plus(j.debit).minus(j.credit),new Decimal(0));
    return {Line:label,Amount:D(amount)};
  }).filter(row=>!new Decimal(row.Amount).isZero());
  const gross=revenue.minus(cogs);
  const totalExpenses=expenses.reduce((n,row)=>n.plus(row.Amount),new Decimal(0));
  const netProfit=gross.plus(otherIncome).minus(totalExpenses);
  const rows:ReportRow[]=[
    {Line:'Net sales (excluding VAT)',Amount:D(revenue)},
    {Line:'Cost of goods sold',Amount:D(cogs)},
    {Line:'Gross profit',Amount:D(gross)},
    ...otherIncomeRows,
    ...(otherIncomeRows.length?[{Line:'Total other income',Amount:D(otherIncome)}]:[]),
    ...expenses,
    {Line:'Total operating expenses',Amount:D(totalExpenses)},
    {Line:'Net profit',Amount:D(netProfit)},
  ];
  return done(rows,`Profit and loss for ${f.from} to ${f.to}, based on confirmed sales net of returns, approved moving weighted-average COGS, explicitly classified other-income vouchers, and classified expense journal postings. Ordinary customer receipts and transfers are excluded from income. Only recorded transactions are included; unposted items are not estimated.`);
 }
 if(f.view==='balance'){const st=stockRows();const r=(Item:string,Value:string)=>({Item,Value});return done([r('Cash in hand',D(accBal(c=>c==='cash'))),r('Bank & digital wallets',D(accBal(c=>c==='bank'||c==='wallet'))),r('Receivables (customers owe you)',D(accBal(c=>c==='receivable'))),r('Payables (you owe suppliers)',D(accBal(c=>c==='payable').neg())),r('Active items',String(st.length)),r('Low stock items',String(st.filter(x=>x['Status']==='LOW STOCK').length)),r(`Sales ${f.from} to ${f.to}`,D(net('sale','sale_return'))),r(`Purchases ${f.from} to ${f.to}`,D(net('purchase','purchase_return')))],`Balances as at ${f.to} from recorded postings; opening balances not established.`);}
 if(f.view==='staff'){
  if(!f.userId)return done([],'Select a staff member to view transaction-level activity. Only the selected staff member’s authorized records are included.');
  type StaffEvent={Date:string;Type:string;Reference:string;'Staff member':string;Party:string;Amount:string;'Money in':string;'Money out':string;Quantity:string;Branch:string;Reason:string;'Source type':string;'Source ID':string;'Transaction key':string};
  const rows:StaffEvent[]=[];
  const selected=(type:string)=>f.account==='all'||f.account===type;
  const staffSelected=(id:string|undefined)=>!f.userId||id===f.userId;
  const partyName=(id:string|null|undefined)=>s.parties.find(p=>p.id===id)?.name??'Walk-in / unassigned';
  const branchName=(id:string)=>s.branches.find(b=>b.id===id)?.name??id;
  const docType:Record<string,string>={sale:'Sales invoice',sale_return:'Sales return',purchase:'Purchase bill',purchase_return:'Purchase return'};
  for(const d of docsIn.filter(d=>docType[d.kind]&&staffSelected(d.actor_id))){
   const isReturn=d.kind.endsWith('_return');
   const amount=new Decimal(d.total).times(isReturn?-1:1);
   if(!selected(d.kind))continue;
   rows.push({Date:d.document_date,Type:docType[d.kind]!,Reference:d.reference,'Staff member':actor(d.actor_id),Party:partyName(d.party_id),Amount:D(amount),'Money in':'','Money out':'',Quantity:'',Branch:branchName(d.branch_id),Reason:'Confirmed document', 'Source type':'document','Source ID':d.id,'Transaction key':d.id});
  }
  const documentById=new Map(s.documents.map(d=>[d.id,d]));
  for(const p of s.payments.filter(p=>inScope(p)&&p.payment_date>=f.from&&p.payment_date<=f.to&&staffSelected(p.actor_id))){
   const type=p.direction==='in'?'Payment received':'Payment paid';const key=p.direction==='in'?'payment_in':'payment_out';if(!selected(key))continue;
   const doc=documentById.get(p.document_id);
   rows.push({Date:p.payment_date,Type:type,Reference:p.reference,'Staff member':actor(p.actor_id),Party:partyName(doc?.party_id),Amount:D(p.amount),'Money in':p.direction==='in'?D(p.amount):'','Money out':p.direction==='out'?D(p.amount):'',Quantity:'',Branch:branchName(p.branch_id),Reason:p.method,'Source type':'payment','Source ID':p.id,'Transaction key':p.id});
  }
  const voucherById=new Map(s.vouchers.map(v=>[v.id,v]));
  for(const j of J.filter(j=>j.entry_date>=f.from&&j.entry_date<=f.to&&j.account_code.startsWith('income_')&&!new Decimal(j.credit).minus(j.debit).isZero()&&staffSelected(j.actor_id??voucherById.get(j.source_id)?.actor_id))){
   if(!selected('other_income'))continue;const voucher=voucherById.get(j.source_id);const amount=new Decimal(j.credit).minus(j.debit);const received=amount.gt(0);
   rows.push({Date:j.entry_date,Type:received?'Other income received':'Other income reversal',Reference:voucher?.reference??j.source_id,'Staff member':actor(j.actor_id??voucher?.actor_id),Party:'',Amount:D(amount),'Money in':received?D(amount):'','Money out':received?'':D(amount.abs()),Quantity:'',Branch:branchName(j.branch_id),Reason:voucher?.reason??j.account_code.replace('income_','').replaceAll('_',' '),'Source type':'journal','Source ID':j.source_id,'Transaction key':j.source_id});
  }
  for(const j of J.filter(j=>j.entry_date>=f.from&&j.entry_date<=f.to&&j.account_code.startsWith('expense_')&&staffSelected(j.actor_id??voucherById.get(j.source_id)?.actor_id))){
   if(!selected('expense'))continue;
   const voucher=voucherById.get(j.source_id);const amount=new Decimal(j.debit).minus(j.credit);
   rows.push({Date:j.entry_date,Type:'Expense posted',Reference:voucher?.reference??j.source_id,'Staff member':actor(j.actor_id??voucher?.actor_id),Party:'',Amount:D(amount),'Money in':'','Money out':amount.gt(0)?D(amount):'',Quantity:'',Branch:branchName(j.branch_id),Reason:voucher?.reason??j.account_code.replace('expense_','').replaceAll('_',' '),'Source type':'journal','Source ID':j.source_id,'Transaction key':j.source_id});
  }
  for(const m of s.movements.filter(m=>inScope(m)&&m.movement_date>=f.from&&m.movement_date<=f.to&&staffSelected(m.actor_id))){
   const qty=new Decimal(m.quantity);const key=qty.gte(0)?'stock_in':'stock_out';if(!selected(key))continue;
   rows.push({Date:m.movement_date,Type:qty.gte(0)?'Stock received':'Stock issued',Reference:m.reference,'Staff member':actor(m.actor_id),Party:'',Amount:'','Money in':'','Money out':'',Quantity:qty.abs().toFixed(3),Branch:branchName(m.branch_id),Reason:m.reason, 'Source type':'stock','Source ID':m.id,'Transaction key':m.id});
  }
  rows.sort((a,b)=>a.Date.localeCompare(b.Date)||a.Type.localeCompare(b.Type)||a.Reference.localeCompare(b.Reference));
  return done(rows, 'Transaction-level staff activity from confirmed documents, recorded payments, posted expense journals and stock movements. The Posted by filter is applied to each source record; transaction-type filtering does not change or combine the underlying records.');
 }
 if(f.view==='daybook'){
  const label:Record<string,string>={sale:'Sale bill',sale_return:'Sales return',purchase:'Purchase bill',purchase_return:'Purchase return'};
  const documents:ReportRow[]=docsIn.filter(d=>label[d.kind]).map(d=>{const value=D(d.kind.endsWith('_return')?new Decimal(d.total).neg():d.total);return {Date:d.document_date,Type:label[d.kind]!,Reference:d.reference,'Sales / return value':d.kind==='sale'||d.kind==='sale_return'?value:'','Purchase / return value':d.kind==='purchase'||d.kind==='purchase_return'?value:'','Money in':'','Money out':'','Expense amount':'','Posted by':actor(d.actor_id)};});
  const payments:ReportRow[]=s.payments.filter(p=>inScope(p)&&p.payment_date>=f.from&&p.payment_date<=f.to).map(p=>({Date:p.payment_date,Type:p.direction==='in'?'Payment received':'Payment paid',Reference:p.reference,'Sales / return value':'','Purchase / return value':'','Money in':p.direction==='in'?D(p.amount):'','Money out':p.direction==='in'?'':D(p.amount),'Expense amount':'','Posted by':actor(p.actor_id)}));
  const otherIncome:ReportRow[]=J.filter(j=>j.account_code.startsWith('income_')&&j.entry_date>=f.from&&j.entry_date<=f.to&&!new Decimal(j.credit).minus(j.debit).isZero()).map(j=>{const amount=new Decimal(j.credit).minus(j.debit);return {Date:j.entry_date,Type:amount.gt(0)?'Other income posted':'Other income reversal',Reference:s.vouchers.find(v=>v.id===j.source_id)?.reference??j.source_id,'Sales / return value':'','Purchase / return value':'','Money in':amount.gt(0)?D(amount):'','Money out':amount.lt(0)?D(amount.abs()):'','Expense amount':'','Posted by':actor(j.actor_id)};});
  const expenses:ReportRow[]=J.filter(j=>j.account_code.startsWith('expense_')&&j.entry_date>=f.from&&j.entry_date<=f.to).map(j=>({Date:j.entry_date,Type:'Expense posted',Reference:j.account_code.replace('expense_','').replaceAll('_',' '),'Sales / return value':'','Purchase / return value':'','Money in':'','Money out':'','Expense amount':D(new Decimal(j.debit).minus(j.credit)),'Posted by':actor(j.actor_id)}));
  const rows=[...documents,...payments,...otherIncome,...expenses].sort((a,b)=>String(a.Date).localeCompare(String(b.Date))||String(a.Type).localeCompare(String(b.Type))||String(a.Reference).localeCompare(String(b.Reference)));
  const salesValue=rows.reduce((n,r)=>n.plus(r['Sales / return value']||0),new Decimal(0));
  const purchaseValue=rows.reduce((n,r)=>n.plus(r['Purchase / return value']||0),new Decimal(0));
  const tin=rows.reduce((n,r)=>n.plus(r['Money in']||0),new Decimal(0));
  const tout=rows.reduce((n,r)=>n.plus(r['Money out']||0),new Decimal(0));
  const expenseTotal=rows.reduce((n,r)=>n.plus(r['Expense amount']||0),new Decimal(0));
  return done(rows.length?[...rows,{Date:'',Type:'TOTAL',Reference:'','Sales / return value':D(salesValue),'Purchase / return value':D(purchaseValue),'Money in':D(tin),'Money out':D(tout),'Expense amount':D(expenseTotal),'Posted by':''}]:[],`Sales net of returns ${D(salesValue)} · Purchases net of returns ${D(purchaseValue)} · Money received ${D(tin)} · Money paid ${D(tout)} · Expenses posted ${D(expenseTotal)}. Bill values, actual payments and expense postings are shown separately so they are not added together as cash movement.`);
 }
 if(f.view==='cash'){const test=(c:string)=>c==='cash';let run=accBal(test,new Date(Date.parse(f.from)-86400000).toISOString().slice(0,10));const opening=run;const openingRow:ReportRow={Date:f.from,Particular:'Opening balance',Notes:'Balance brought forward',Remarks:'','Money In':'','Money Out':'',Balance:D(opening)};const transactions=J.filter(j=>test(j.account_code)&&j.entry_date>=f.from&&j.entry_date<=f.to).sort((a,b)=>a.entry_date.localeCompare(b.entry_date)||a.created_at.localeCompare(b.created_at)||a.id.localeCompare(b.id));const rows:ReportRow[]=transactions.map(j=>{run=run.plus(j.debit).minus(j.credit);const doc=s.documents.find(d=>d.id===j.source_id);const payment=s.payments.find(p=>p.id===j.source_id);const voucher=s.vouchers.find(v=>v.id===j.source_id);const partyName=doc?.party_id?s.parties.find(p=>p.id===doc.party_id)?.name:'';const particular=doc?.reference??payment?.reference??voucher?.reference??j.source_id;const notes=payment?.method??doc?.kind??j.source_type;return {Date:j.entry_date,Particular:partyName?`${particular} · ${partyName}`:particular,Notes:notes,Remarks:voucher?.reason??'','Money In':D(j.debit),'Money Out':D(j.credit),Balance:D(run)};});if(transactions.length||!opening.isZero())rows.unshift(openingRow);const moneyIn=transactions.reduce((n,j)=>n.plus(j.debit),new Decimal(0));const moneyOut=transactions.reduce((n,j)=>n.plus(j.credit),new Decimal(0));return done(rows,`Opening ${D(opening)} · Closing ${D(run)}. Cash in hand is based on posted cash-account journal entries only.`,{'Opening Balance':D(opening),'Money In':D(moneyIn),'Money Out':D(moneyOut),'Closing Balance':D(run)});}
 if(f.view==='bank'){const test=(c:string)=>c==='bank'||c==='wallet';let run=accBal(test,new Date(Date.parse(f.from)-86400000).toISOString().slice(0,10));const opening=run;const rows:ReportRow[]=J.filter(j=>test(j.account_code)&&j.entry_date>=f.from&&j.entry_date<=f.to).sort((a,b)=>a.entry_date.localeCompare(b.entry_date)||a.created_at.localeCompare(b.created_at)).map(j=>{run=run.plus(j.debit).minus(j.credit);const doc=s.documents.find(d=>d.id===j.source_id);return {Date:j.entry_date,Account:j.account_code,Reference:doc?.reference??j.source_type,In:D(j.debit),Out:D(j.credit),Balance:D(run)};});return done(rows,`Opening ${D(opening)} · Closing ${D(run)}.`);}
  const userId=supportsUser(f.view)?f.userId:undefined;
 const scoped=(r:{business_id:string;branch_id:string})=>r.business_id===f.businessId&&(!f.branchId||r.branch_id===f.branchId);
 const branch=(id:string)=>s.branches.find(b=>b.id===id)?.name??id;
 if(unavailableReports[f.view])return{rows:[] as ReportRow[],totals:{debit:'0.00',credit:'0.00',difference:'0.00'},evidence:[],hasRecords:false,notice:unavailableReports[f.view]};
 if(f.view==='stock'||f.view==='lowstock'){
 const movements=s.movements.filter(m=>scoped(m)&&m.movement_date<=f.to);let rows:ReportRow[]=[];
 if(f.view==='stock'){
  const running=new Map<string,Decimal>();
  for(const m of movements.filter(m=>m.movement_date<f.from)) {const key=`${m.branch_id}:${m.variant_id}`;running.set(key,(running.get(key)??new Decimal(0)).plus(m.quantity));}
  const ordered=movements.filter(m=>m.movement_date>=f.from).sort((a,b)=>a.movement_date.localeCompare(b.movement_date)||a.created_at.localeCompare(b.created_at)||a.id.localeCompare(b.id));
  rows=ordered.flatMap(m=>{
   const key=`${m.branch_id}:${m.variant_id}`;const change=new Decimal(m.quantity);const balance=(running.get(key)??new Decimal(0)).plus(change);running.set(key,balance);
   if(userId&&m.actor_id!==userId)return [];
   const variant=s.variants.find(v=>v.id===m.variant_id);
   return [{Date:m.movement_date,'Posted at':m.created_at,Branch:branch(m.branch_id),Product:variant?.name??m.variant_id,SKU:variant?.sku??'',Direction:change.gte(0)?'Stock In':'Stock Out',Quantity:change.abs().toFixed(3),'Balance after':balance.toFixed(3),Kind:m.kind,Reference:m.reference,Reason:m.reason,'Posted by':actor(m.actor_id),'User ID':m.actor_id,'Movement ID':m.id,'Source type':m.source_type,'Source ID':m.source_id}];
  });
 }
 else {const balances=new Map<string,Decimal>();for(const m of movements){const key=`${m.branch_id}:${m.variant_id}`;balances.set(key,(balances.get(key)??new Decimal(0)).plus(m.quantity));}rows=s.branches.filter(b=>!f.branchId||b.id===f.branchId).flatMap(b=>s.variants.filter(v=>v.business_id===f.businessId&&v.is_active).flatMap(v=>{const quantity=balances.get(`${b.id}:${v.id}`)??new Decimal(0);if(quantity.gt(v.reorder_level))return[];return[{'As at':f.to,Branch:b.name,Product:v.name,SKU:v.sku,Unit:v.unit,'On hand':quantity.toFixed(3),Threshold:new Decimal(v.reorder_level).toFixed(3)}];}));}
 return{rows,totals:{debit:'0.00',credit:'0.00',difference:'0.00'},evidence:[],hasRecords:rows.length>0,notice:f.view==='lowstock'?`Whole-branch quantities as at ${f.to}; all posting users included.`:`Stock dates use ${s.timezone}.`};
 }
 const ledgerView=['ledger','statement','customer','supplier','cashbook','cashflow','expenses'].includes(f.view);
 const filtered={...s,journals:s.journals.filter(j=>!ledgerView||!userId||j.actor_id===userId)};
 const mapped:ReportInput={...f,view:f.view==='sales_returns'?'sales':f.view==='purchase_returns'?'purchases':f.view==='customer'||f.view==='supplier'?'statement':f.view==='receivables'||f.view==='payables'?'outstanding':f.view==='cashflow'?'cashbook':f.view,account:f.view==='customer'?'receivable':f.view==='supplier'?'payable':f.account};
 const report=buildReport(filtered,mapped);
 let rows=report.rows;
 if(['sales','purchases','sales_returns','purchase_returns'].includes(f.view))rows=rows.filter(r=>(f.view!=='sales_returns'||s.documents.find(d=>d.id===r['Source ID'])?.kind==='sale_return')&&(f.view!=='purchase_returns'||s.documents.find(d=>d.id===r['Source ID'])?.kind==='purchase_return')&&(!userId||s.documents.find(d=>d.id===r['Source ID'])?.actor_id===userId));
 if(['outstanding','receivables','payables'].includes(f.view))rows=rows.filter(r=>(!userId||s.documents.find(d=>d.id===r['Source ID'])?.actor_id===userId)&&(f.view!=='receivables'||r['Kind']==='sale')&&(f.view!=='payables'||r['Kind']==='purchase'));
 rows=rows.map(r=>{const sourceId=r['Source ID'];const journal=s.journals.find(j=>j.source_id===sourceId);const doc=s.documents.find(d=>d.id===sourceId);const actorId=doc?.actor_id??journal?.actor_id;return sourceId?{...r,Branch:branch(doc?.branch_id??journal?.branch_id??''),'Posted by':actor(actorId),'User ID':actorId??''}:r;});
 let notice=userId?'User posting subset — not a complete business balance.':'Recorded postings only; opening balances not established and not externally reconciled.';
 if(['outstanding','receivables','payables'].includes(f.view))notice=`Invoices dated ${f.from} — ${f.to}; balances as at ${f.to}. All linked settlements included. Invoice age is not overdue age.`;
 if(['sales','purchases','sales_returns','purchase_returns'].includes(f.view)){const total=rows.reduce((sum,r)=>sum.plus(r['Total']??0),new Decimal(0));notice=`${f.view==='sales'||f.view==='sales_returns'?'Sales':'Purchases'}${f.view.endsWith('_returns')?' returns':' net of returns'}: ${s.currency} ${total.toFixed(2)}. ${f.view==='sales'?'Profit is not included until costing is validated. ':''}${userId?' Original document posting user selected.':''}`;}
 if(f.view==='cashflow')notice='Recorded cash/bank/wallet movement book only — not a classified cash-flow statement.';
 if(f.view==='vat')notice='Configured VAT postings only — not a statutory tax filing.';
 if(f.view==='customer'||f.view==='supplier'){const party=s.parties.find(p=>p.id===f.partyId);if(party?.kind!==(f.view==='customer'?'customer':'supplier'))rows=[];}
 return{...report,rows,notice};
}