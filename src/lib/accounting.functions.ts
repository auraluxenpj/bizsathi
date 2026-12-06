import {createServerFn} from '@tanstack/react-start';
import {requireSupabaseAuth} from '@/integrations/supabase/auth-middleware';
import {reportInput} from './accounting';
import {businessSnapshotSchema,buildBusinessReport,paginateRows,reportContext,reportSummary} from './business-reports';
import {setResponseHeader} from '@tanstack/react-start/server';
export const getAccountingReport=createServerFn({method:'GET'}).middleware([requireSupabaseAuth]).inputValidator(reportInput).handler(async({data,context})=>{
 setResponseHeader('Cache-Control','no-store');
 const result=await context.supabase.rpc('read_business_report_snapshot',{_business_id:data.businessId,...(data.branchId&&data.view!=='bank'?{_branch_id:data.branchId}:{}),_through:data.to});
 if(result.error)throw new Error('Reports could not be loaded. Check your business and branch access.');
 const snapshot=businessSnapshotSchema.parse(result.data);
 if(data.view==='bank'){
  const balanceResult=await context.supabase.rpc('account_balances',{_business:data.businessId});
  if(balanceResult.error)throw new Error('Named bank and wallet accounts could not be loaded. Check accountant access.');
  const balanceData=balanceResult.data as {accounts?:Array<{id:string;name:string;kind:string;isActive:boolean;balance:number}>};
  const accountChoices=(balanceData.accounts??[]).filter(a=>a.kind==='bank'||a.kind==='wallet').map(a=>({id:a.id,name:a.name+' · '+(a.kind==='wallet'?'Digital wallet':'Bank'),kind:a.kind,balance:Number(a.balance)}));
  const selected=data.account==='all'?accountChoices:accountChoices.filter(a=>a.id===data.account);
  const ids=selected.map(a=>a.id);const movements:Array<{id:number;account_id:string;amount:string|number;source_type:string;source_id:string;entry_date:string;memo:string}>=[];
  if(ids.length){for(let o=0;;o+=1000){const page=await context.supabase.from('account_movements').select('id,account_id,amount,source_type,source_id,entry_date,memo').eq('business_id',data.businessId).in('account_id',ids).lte('entry_date',data.to).order('entry_date').order('id').range(o,o+999);if(page.error)throw new Error('Named account movements could not be loaded.');movements.push(...(page.data??[]) as typeof movements);if((page.data?.length??0)<1000)break;}}
  const DecimalClass=(await import('decimal.js')).default;
  const balances=new Map<string,import('decimal.js').default>(selected.map(a=>[a.id,new DecimalClass(0)]));
  for(const m of movements.filter(m=>m.entry_date<data.from)){balances.set(m.account_id,(balances.get(m.account_id)??new DecimalClass(0)).plus(m.amount));}
  const rows:Record<string,string>[]=[];
  for(const a of selected){const opening=balances.get(a.id)??new DecimalClass(0);rows.push({Date:data.from,Account:a.name,Particular:'Opening balance',Memo:'',In:'',Out:'',Balance:opening.toFixed(2),'Source type':'opening','Source ID':''});}
  for(const m of movements.filter(m=>m.entry_date>=data.from).sort((a,b)=>a.entry_date.localeCompare(b.entry_date)||a.id-b.id)){
   const a=selected.find(x=>x.id===m.account_id);if(!a)continue;const amount=new DecimalClass(m.amount);const next=(balances.get(m.account_id)??new DecimalClass(0)).plus(amount);balances.set(m.account_id,next);
   rows.push({Date:m.entry_date,Account:a.name,Particular:m.source_type==='payment'?'Payment':'Voucher',Memo:m.memo??'',In:amount.gt(0)?amount.toFixed(2):'',Out:amount.lt(0)?amount.abs().toFixed(2):'',Balance:next.toFixed(2),'Source type':m.source_type,'Source ID':m.source_id});
  }
  const openingTotal=selected.reduce((n,a)=>n.plus(rows.find(r=>r.Account===a.name&&r.Particular==='Opening balance')?.Balance??0),new DecimalClass(0));
  const closingTotal=selected.reduce((n,a)=>n.plus(balances.get(a.id)??0),new DecimalClass(0));
  const filteredRows=rows.filter(r=>r.Particular==='Opening balance'||r.Date>=data.from&&r.Date<=data.to);
  const {rows:pageRows,total,page}=paginateRows(filteredRows,data.page,data.export);
  const summary={'Opening balance':openingTotal.toFixed(2),'Closing balance':closingTotal.toFixed(2),'Named accounts':String(selected.length)};
  const notice='Named bank and wallet sub-ledger only. Branch filtering is not available because account movements do not store branch attribution. Unassigned general-ledger balances are excluded.';
  return {rows:pageRows,total,page,summary,totals:{debit:'0.00',credit:'0.00',difference:'0.00'},hasRecords:rows.length>0,hasNamedAccounts:accountChoices.length>0,accountChoices,branches:snapshot.branches,parties:snapshot.parties,periods:snapshot.periods,users:snapshot.users,variants:snapshot.variants,categories:[],currency:snapshot.currency,timezone:snapshot.timezone,notice,context:{Report:'Bank & wallet statement',From:data.from,Through:data.to,'Branch filter':'Not applicable · account movements have no branch attribution','User filter':'All account movements',Currency:snapshot.currency,...summary}};
 }const docLines:import('./business-reports').DocLines=[];if(data.view==='profit'||data.view==='sales'||data.view==='sizes'||data.view==='costing'||data.view==='discounts'||data.view==='itemdetail'){for(let o=0;;o+=1000){let q=context.supabase.from('commerce_documents').select('id,kind,document_date,branch_id,lines').eq('business_id',data.businessId).eq('status','confirmed').in('kind',data.view==='sizes'?['sale','sale_return']:data.view==='costing'?['sale','sale_return','purchase','purchase_return','goods_receipt']:data.view==='discounts'?['sale','sale_return','purchase','purchase_return']:['sale','sale_return','purchase','purchase_return']).lte('document_date',data.to).order('id').range(o,o+999);if(data.branchId)q=q.eq('branch_id',data.branchId);const r=await q;if(r.error)throw new Error('Reports could not be loaded.');docLines.push(...(r.data??[]));if((r.data?.length??0)<1000)break;}}const itemCosts=new Map<string,{purchasePrice:import('decimal.js').default;sellingPrice:import('decimal.js').default}>();let canViewCosts=false;if(data.view==='costing'){const access=await context.supabase.rpc('has_permission',{_business:data.businessId,_perm:'other.purchase_price'});canViewCosts=!access.error&&access.data===true;if(canViewCosts){const {default:Dec}=await import('decimal.js');for(let o=0;;o+=1000){const r=await context.supabase.from('product_variants').select('id,purchase_price,selling_price').eq('business_id',data.businessId).order('id').range(o,o+999);if(r.error)throw new Error('Reports could not be loaded.');for(const v of r.data??[])if(Number(v.purchase_price)>0)itemCosts.set(v.id,{purchasePrice:new Dec(v.purchase_price),sellingPrice:new Dec(v.selling_price)});if((r.data??[]).length<1000)break;}}}const costEvents:import('./business-reports').InventoryCostEventSnapshot[]=[];
 if(data.view==='valuation'||data.view==='profit'||data.view==='itemlist'){
  for(let o=0;;o+=1000){
   let q=context.supabase.from('inventory_cost_events').select('business_id,branch_id,variant_id,event_type,quantity_delta,value_delta,unit_cost,valuation_status,event_date,event_at,source_id').eq('business_id',data.businessId).lte('event_date',data.to).order('event_date').order('event_at').range(o,o+999);
   if(data.branchId)q=q.eq('branch_id',data.branchId);
   const r=await q;if(r.error)throw new Error('Inventory valuation evidence could not be loaded.');
   costEvents.push(...(r.data??[]).map(e=>({...e,valuation_status:e.valuation_status as 'valued'|'unvalued'|'blocked'})));
   if((r.data?.length??0)<1000)break;
  }
 }
 const catalogueVariants:import('./business-reports').ItemListVariant[]=[];let categories:string[]=[];let itemListCanViewCosts=false;
 if(data.view==='itemlist'){
  const access=await context.supabase.rpc('has_permission',{_business:data.businessId,_perm:'other.purchase_price'});itemListCanViewCosts=!access.error&&access.data===true;
  const selectFields=`id,business_id,name,sku,barcode,unit,selling_price,mrp,wholesale_price,reorder_level,is_active,products!product_variants_business_id_product_id_fkey(category)${itemListCanViewCosts?',purchase_price':''}`;
  for(let o=0;;o+=1000){const page=await context.supabase.from('product_variants').select(selectFields).eq('business_id',data.businessId).order('name').order('id').range(o,o+999);if(page.error)throw new Error('Item list catalogue could not be loaded.');for(const v of page.data??[]){const related=(v as typeof v & {products?:{category?:string|null}|null}).products;const category=related?.category??null;catalogueVariants.push({...v,category,purchase_price:itemListCanViewCosts?String((v as Record<string,unknown>)['purchase_price']??'0'):undefined} as import('./business-reports').ItemListVariant);if(category)categories.push(category);}if((page.data??[]).length<1000)break;}
  categories=[...new Set(categories)].sort((a,b)=>a.localeCompare(b));
 }
 const report=buildBusinessReport(snapshot,data,docLines,itemCosts,data.view==='itemlist'?itemListCanViewCosts:canViewCosts,costEvents,catalogueVariants);let availableRows=report.hasRecords?report.rows:[];
 if(data.view==='discounts'&&data.search?.trim()){const term=data.search.trim().toLocaleLowerCase();availableRows=availableRows.filter(row=>String(row['Party Name']??'').toLocaleLowerCase().includes(term));}
 if((data.view==='sales'||data.view==='purchases'||data.view==='purchase_tax')&&availableRows.length){const pans=new Map<string,string>();for(let o=0;;o+=1000){const r=await context.supabase.from('parties').select('id,pan_vat_number').eq('business_id',data.businessId).order('id').range(o,o+999);if(r.error)break;for(const p of r.data??[])if(p.pan_vat_number)pans.set(p.id,String(p.pan_vat_number));if((r.data?.length??0)<1000)break;}
  const partyOf=new Map(snapshot.documents.map(d=>[d.id,d.party_id]));
  availableRows=availableRows.map(row=>{const id=row['Source ID'];const pid=id?partyOf.get(String(id)):null;const out:typeof row={};for(const [k,v] of Object.entries(row)){out[k]=v;if(k==='Party')out['PAN/VAT No.']=pid?pans.get(pid)??'':'';}return out;});}const summary={...('summary' in report?(report.summary??{}):{}),...reportSummary(availableRows,data.view)};
 if(data.view==='cash'&&data.search?.trim()){const term=data.search.trim().toLocaleLowerCase();availableRows=availableRows.filter(row=>Object.values(row).some(value=>String(value).toLocaleLowerCase().includes(term)));}
 const {rows,total,page}=paginateRows(availableRows,data.page,data.export);
 const sourceIds=new Set(rows.map(r=>r['Source ID']).filter(Boolean));
 return {rows,total,page,summary,totals:report.totals,hasRecords:report.hasRecords,evidence:report.evidence.filter(e=>sourceIds.has(e.source_id)),branches:snapshot.branches,parties:snapshot.parties,periods:snapshot.periods,users:snapshot.users,variants:snapshot.variants,categories,currency:snapshot.currency,timezone:snapshot.timezone,notice:report.notice,context:{...reportContext(data,snapshot),...summary}};
});