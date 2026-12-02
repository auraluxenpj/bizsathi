import type { Json } from '@/integrations/supabase/types';
import { createServerFn } from '@tanstack/react-start';
import { z } from 'zod';
import { requireSupabaseAuth } from '@/integrations/supabase/auth-middleware';
import { tenantInput } from './business-schemas';
import { catalogueInput, catalogueBranchImportInput, partyInput, stockInput, variantEditInput } from './inventory-schemas';
import { googleSheetCatalogueInput } from './google-sheet-catalogue';
export const fetchGoogleSheetCatalogue = createServerFn({method:'POST'}).middleware([requireSupabaseAuth]).inputValidator(googleSheetCatalogueInput).handler(async ({data,context})=>{
 const {data:member,error}=await context.supabase.rpc('is_business_member',{_business_id:data.businessId});
 const {data:admin,error:roleError}=await context.supabase.rpc('has_business_role',{_business_id:data.businessId,_min_role:'admin'});
 if(error || roleError || !member || !admin) throw new Error('Administrator access to this business is required.');
 const {readGoogleSheetCatalogue}=await import('./google-sheet-catalogue.server');
 try {
  return await readGoogleSheetCatalogue(data,{serviceAccountJson:process.env['GOOGLE_SERVICE_ACCOUNT_JSON']});
 } catch(error) {
  if(error instanceof Error && (error.name==='TimeoutError' || error.name==='TypeError')) throw new Error('Google Sheets could not be reached. Check the URL and try again.');
  throw error;
 }
});
const websitePublicationInput = z.object({businessId:z.string().uuid(),productId:z.string().uuid(),published:z.boolean()});
export const setWebsitePublication = createServerFn({method:'POST'}).middleware([requireSupabaseAuth]).inputValidator(websitePublicationInput).handler(async ({data,context})=>{
 const {data:allowed,error:accessError}=await context.supabase.rpc('has_business_role',{_business_id:data.businessId,_min_role:'admin'});
 if(accessError || !allowed) throw new Error('Administrator access is required to publish products.');
 const {data:product,error}=await context.supabase.from('products').update({website_published:data.published}).eq('business_id',data.businessId).eq('id',data.productId).select('id,website_published').single();
 if(error || !product) throw new Error('Website publication status could not be updated.');
 return {published:product.website_published};
});
export const getInventory = createServerFn({method:'GET'}).middleware([requireSupabaseAuth]).inputValidator(tenantInput).handler(async ({data,context})=>{
 const {data:member,error:accessError}=await context.supabase.rpc('is_business_member',{_business_id:data.businessId});
 if(accessError || !member) throw new Error('Business access is required.');
 const variants=[]; const parties=[];
 for(let offset=0;;offset+=1000){ const page=await context.supabase.from('product_variants').select('*,products!product_variants_business_id_product_id_fkey(name,category,is_active,catalogue_sizes,website_published)').eq('business_id',data.businessId).order('catalogue_serial',{ascending:true}).order('id').range(offset,offset+999); if(page.error) throw new Error('Products could not be loaded.'); variants.push(...(page.data ?? [])); if((page.data?.length ?? 0)<1000) break; }
 for(let offset=0;;offset+=1000){ const page=await context.supabase.from('parties').select('*').eq('business_id',data.businessId).order('id').range(offset,offset+999); if(page.error) throw new Error('Contacts could not be loaded.'); parties.push(...(page.data ?? [])); if((page.data?.length ?? 0)<1000) break; }
 const movements=[];
 for(let offset=0;;offset+=1000){const page=await context.supabase.from('commerce_stock_movements').select('id,variant_id,branch_id,quantity,kind,reference,reason,created_at,document_id').eq('business_id',data.businessId).order('created_at',{ascending:false}).order('id').range(offset,offset+999);if(page.error)throw new Error('Invoice stock history could not be loaded.');movements.push(...(page.data??[]).map(m=>({...m,operation_id:m.document_id})));if((page.data?.length??0)<1000)break;}
 for(let offset=0;;offset+=1000){const page=await context.supabase.from('stock_movements').select('id,variant_id,branch_id,quantity,kind,reference,reason,created_at,operation_id').eq('business_id',data.businessId).order('created_at',{ascending:false}).order('id').range(offset,offset+999);if(page.error)throw new Error('Stock history could not be loaded.');movements.push(...(page.data ?? []));if((page.data?.length ?? 0)<1000)break;}
 for(let offset=0;;offset+=1000){const page=await context.supabase.from('website_inventory_movements').select('id,reservation_id,variant_id,branch_id,quantity,reference,created_at').eq('business_id',data.businessId).order('created_at',{ascending:false}).order('id').range(offset,offset+999);if(page.error)throw new Error('Website stock history could not be loaded.');movements.push(...(page.data ?? []).map(m=>({...m,kind:'website_sale',reason:'Website order stock deduction',operation_id:m.reservation_id??m.id})));if((page.data?.length ?? 0)<1000)break;}
 for(let offset=0;;offset+=1000){const page=await context.supabase.from('website_inventory_return_movements').select('id,return_id,variant_id,branch_id,quantity,reference,created_at').eq('business_id',data.businessId).order('created_at',{ascending:false}).order('id').range(offset,offset+999);if(page.error)throw new Error('Website return stock history could not be loaded.');movements.push(...(page.data ?? []).map(m=>({...m,kind:'website_return',reason:'Website return stock restock',operation_id:m.return_id??m.id})));if((page.data?.length ?? 0)<1000)break;}
 const loyalty=[];
 for(let offset=0;;offset+=1000){const page=await context.supabase.rpc('read_customer_loyalty',{_business_id:data.businessId}).order('mobile').range(offset,offset+999);if(page.error)throw new Error('Customer loyalty could not be loaded.');loyalty.push(...(page.data ?? []));if((page.data?.length ?? 0)<1000)break;}
 const {data:seesCost,error:costError}=await context.supabase.rpc('has_permission',{_business:data.businessId,_perm:'other.purchase_price'});
 const canViewCosts=!costError&&seesCost===true;
 const safeVariants=canViewCosts?variants:variants.map(v=>({...v,purchase_price:0})); // fail closed: cost never leaves the server without permission
 const costPositions:Record<string,{quantity:number;value:number;status:'verified'|'unverified'}>={};
 if(canViewCosts){
  const events=[];
  for(let offset=0;;offset+=1000){const page=await context.supabase.from('inventory_cost_events').select('branch_id,variant_id,quantity_delta,value_delta,valuation_status').eq('business_id',data.businessId).order('event_date').order('event_at').range(offset,offset+999);if(page.error)throw new Error('Verified inventory cost data could not be loaded.');events.push(...(page.data??[]));if((page.data?.length??0)<1000)break;}
  const balances=new Map<string,{quantity:number;value:number;status:boolean}>();
  for(const event of events){const key=event.branch_id+':'+event.variant_id;const current=balances.get(key)??{quantity:0,value:0,status:true};current.quantity+=Number(event.quantity_delta);current.value+=Number(event.value_delta);if(event.valuation_status!=='valued')current.status=false;balances.set(key,current);}
  const stock=new Map<string,number>();for(const movement of movements){const key=movement.branch_id+':'+movement.variant_id;stock.set(key,(stock.get(key)??0)+Number(movement.quantity));}
  for(const [key,balance] of balances){const qty=stock.get(key)??0;const valid=balance.status&&Math.abs(balance.quantity-qty)<0.000001&&balance.value>=-0.005&&(qty>0||Math.abs(balance.value)<0.005);costPositions[key]={quantity:balance.quantity,value:balance.value,status:valid?'verified':'unverified'};}
  for(const [key,qty] of stock)if(qty>0&&!costPositions[key])costPositions[key]={quantity:qty,value:0,status:'unverified'};
 }
 return {variants:safeVariants,parties,loyalty,canViewPurchasePrice:canViewCosts,costPositions,movements:movements.sort((a,b)=>b.created_at.localeCompare(a.created_at))};
});
export const saveCatalogue = createServerFn({method:'POST'}).middleware([requireSupabaseAuth]).inputValidator(catalogueInput).handler(async ({data,context})=>{
 const {data:count,error}=await context.supabase.rpc('save_catalogue_variant',{_business_id:data.businessId,_rows:data.rows.map(({opening_stock:_o,...row})=>row)});
 if(error) throw new Error('Products were not saved. Check administrator access and duplicate product variants, SKUs or barcodes.');
 const stocked=data.rows.filter(r=>r.opening_stock>0); let opened=0; const skipped:string[]=[];
 if(data.openingBranchId&&stocked.length){
  const ids=new Map<string,string>();
  for(let i=0;i<stocked.length;i+=200){const {data:found}=await context.supabase.from('product_variants').select('id,sku').eq('business_id',data.businessId).in('sku',stocked.slice(i,i+200).map(r=>r.sku));for(const v of found ?? [])ids.set(v.sku,v.id);}
  for(const r of stocked){const variantId=ids.get(r.sku);if(!variantId){skipped.push(r.sku);continue;}
   const {error:stockError}=await context.supabase.rpc('post_stock_request',{_request:{businessId:data.businessId,id:crypto.randomUUID(),variantId,branchId:data.openingBranchId,destinationBranchId:null,kind:'opening',quantity:r.opening_stock,approvedUnitCost:r.purchase_price,reference:'Item import',reason:'Opening stock from sheet import'}});
   if(stockError)skipped.push(r.sku);else opened++;}
 }
 return {count,opened,skipped};
});
export const importCatalogueBranchStock = createServerFn({method:'POST'}).middleware([requireSupabaseAuth]).inputValidator(catalogueBranchImportInput).handler(async ({data,context})=>{
 const {data:result,error}=await context.supabase.rpc('import_catalogue_branch_stock',{
  _business_id:data.businessId,
  _branch_id:data.branchId,
  _rows:data.rows.map(({opening_stock,...row})=>({...row,opening_stock})),
  _sync_stock:data.syncStock,
 });
 if(error) throw new Error(error.message.includes('different model code') || error.message.includes('reserved for a website order') || error.message.includes('Insufficient stock') || error.message.includes('Master Qty') ? error.message : 'Catalogue import / Google Sheets sync failed. No rows were applied. Check branch access, duplicate SKUs, prices and quantities.');
 // The import_catalogue_branch_stock RPC persists catalogue_sizes atomically with SKU updates.
 return result as {inserted:number;updated:number;stock_adjusted:number;stock_units_added:number;stock_units_removed:number;stock_synced:boolean;branch_id:string};
});
export const editVariant = createServerFn({method:'POST'}).middleware([requireSupabaseAuth]).inputValidator(variantEditInput).handler(async ({data,context})=>{
 const {data:allowed,error:accessError}=await context.supabase.rpc('has_business_role',{_business_id:data.businessId,_min_role:'admin'});
 if(accessError || !allowed) throw new Error('Administrator access is required.');
 const v=data.values;
 const {data:existing,error:existingError}=await context.supabase.from('product_variants').select('product_id').eq('business_id',data.businessId).eq('id',data.id).single();
 if(existingError || !existing) throw new Error('Product could not be found.');
 // Product sizes are mastered in AURALUXE. BizSathi must never write catalogue_sizes.
 const {data:canManageCost,error:costPermissionError}=await context.supabase.rpc('has_permission',{_business:data.businessId,_perm:'other.purchase_price'});
 const updateValues={name:v.variant_name,sku:v.sku,model_code:v.model_code || null,barcode:v.barcode || null,unit:v.unit,selling_price:v.selling_price,...(!costPermissionError&&canManageCost===true?{purchase_price:v.purchase_price}:{}),mrp:v.mrp,wholesale_price:v.wholesale_price,reorder_level:v.reorder_level,is_active:v.is_active};
 const {data:saved,error}=await context.supabase.from('product_variants').update(updateValues).eq('business_id',data.businessId).eq('id',data.id).select('id').single();
 if(error || !saved) throw new Error('Variant could not be updated. Check unique SKU and barcode.'); return {ok:true};
});
export const previewUnusedProductSkus=createServerFn({method:'GET'}).middleware([requireSupabaseAuth]).inputValidator(z.object({businessId:z.string().uuid()})).handler(async({data,context})=>{const {data:rows,error}=await context.supabase.rpc('preview_unused_product_skus',{_business_id:data.businessId});if(error)throw new Error('Unused SKU eligibility could not be checked.');return rows??[];});
export const deleteUnusedProductSkus=createServerFn({method:'POST'}).middleware([requireSupabaseAuth]).inputValidator(z.object({businessId:z.string().uuid(),variantIds:z.array(z.string().uuid()).min(1).max(1000)})).handler(async({data,context})=>{const {data:deleted,error}=await context.supabase.rpc('delete_unused_product_skus',{_business_id:data.businessId,_variant_ids:data.variantIds});if(error)throw new Error(error.message.includes('confirmed sale or sales return')?'At least one selected SKU now has a confirmed sale or sales return. Refresh the preview.':'Selected SKUs could not be archived. Refresh the preview and check administrator access.');return{deleted:Number(deleted??0)};});
export const saveParty = createServerFn({method:'POST'}).middleware([requireSupabaseAuth]).inputValidator(partyInput).handler(async ({data,context})=>{
 const {data:allowed,error:accessError}=await context.supabase.rpc('has_business_role',{_business_id:data.businessId,_min_role:'admin'});
 if(accessError || !allowed) throw new Error('Administrator access is required.');
 if(data.id) throw new Error('Changes to existing contacts must be submitted for authority approval.');
 const {businessId,...values}=data;
 const {data:saved,error}=await context.supabase.from('parties').insert({...values,business_id:businessId}).select('id').single();
 if(error || !saved)throw new Error('Contact could not be saved.');return {ok:true};
});

const partyChangeRequestInput=z.object({
 businessId:z.string().uuid(),partyId:z.string().uuid(),operation:z.enum(['edit','delete']),
 proposed:z.object({name:z.string().trim().min(1).max(200).optional(),phone:z.string().max(50).optional(),email:z.string().max(254).optional(),address:z.string().max(500).optional(),pan_vat_number:z.string().max(50).optional(),category:z.string().max(60).optional(),credit_limit:z.number().finite().nonnegative().max(999999999).refine(n=>Math.abs(n*100-Math.round(n*100))<0.00001).nullable().optional()}).strict().optional(),
 reason:z.string().trim().min(3).max(1000),idempotencyKey:z.string().min(8).max(160),
}).superRefine((v,c)=>{if(v.operation==='edit'&&!v.proposed)c.addIssue({code:'custom',path:['proposed'],message:'Enter the requested contact changes.'});if(v.operation==='delete'&&v.proposed)c.addIssue({code:'custom',path:['proposed'],message:'Deactivation does not accept edit fields.'});});
const partyChangeDecisionInput=z.object({requestId:z.string().uuid(),decision:z.enum(['approved','rejected']),reason:z.string().trim().min(3).max(1000)});
const partyChangeExecutionInput=z.object({requestId:z.string().uuid(),idempotencyKey:z.string().min(8).max(160)});
type ApprovalRpc=(name:string,args:Record<string,unknown>)=>Promise<{data:unknown;error:{message:string}|null}>;
export const requestPartyRecordChange=createServerFn({method:'POST'}).middleware([requireSupabaseAuth]).inputValidator(partyChangeRequestInput).handler(async({data,context})=>{
 const rpc=context.supabase.rpc as unknown as ApprovalRpc;
 const {data:requestId,error}=await rpc('request_party_record_change',{_business_id:data.businessId,_party_id:data.partyId,_operation:data.operation,_proposed:(data.proposed??null) as Json,_reason:data.reason,_idempotency_key:data.idempotencyKey});
 if(error||typeof requestId!=='string')throw new Error(error?.message??'Approval request could not be created.');
 return {requestId};
});
export const listPartyRecordChangeRequests=createServerFn({method:'GET'}).middleware([requireSupabaseAuth]).inputValidator(tenantInput).handler(async({data,context})=>{
 const rpc=context.supabase.rpc as unknown as ApprovalRpc;
 const {data:rows,error}=await rpc('list_party_record_change_requests',{_business_id:data.businessId});
 if(error)throw new Error('Party approval history could not be loaded.');
 return (rows??[]) as {request_id:string;source_record_id:string;operation:'edit'|'delete';reason:string;source_snapshot:Record<string,unknown>;proposed_snapshot:Record<string,unknown>|null;requested_by:string;requested_at:string;decision:'pending'|'approved'|'rejected'|'withdrawn';decision_reason:string|null;decided_by:string|null;decided_at:string|null;execution_id:string|null;execution_outcome:'executed'|'failed'|'stale'|'blocked'|null;executed_at:string|null}[];
});
export const decidePartyRecordChange=createServerFn({method:'POST'}).middleware([requireSupabaseAuth]).inputValidator(partyChangeDecisionInput).handler(async({data,context})=>{
 const rpc=context.supabase.rpc as unknown as ApprovalRpc;
 const {data:decisionId,error}=await rpc('decide_record_change_request',{_request_id:data.requestId,_decision:data.decision,_decision_reason:data.reason});
 if(error||typeof decisionId!=='string')throw new Error(error?.message??'Approval decision could not be recorded.');
 return {decisionId};
});
export const executePartyRecordChange=createServerFn({method:'POST'}).middleware([requireSupabaseAuth]).inputValidator(partyChangeExecutionInput).handler(async({data,context})=>{
 const rpc=context.supabase.rpc as unknown as ApprovalRpc;
 const {data:executionId,error}=await rpc('execute_party_record_change',{_request_id:data.requestId,_idempotency_key:data.idempotencyKey});
 if(error||typeof executionId!=='string')throw new Error(error?.message??'Approved contact change could not be executed.');
 return {executionId};
});

const productVariantChangeInput=z.object({
 businessId:z.string().uuid(),variantId:z.string().uuid(),
 proposed:z.object({
  name:z.string().trim().min(1).max(100).optional(),
  barcode:z.string().max(100).nullable().optional(),
  unit:z.string().trim().min(1).max(30).optional(),
  selling_price:z.number().finite().nonnegative().max(999999999).refine(n=>Math.abs(n*100-Math.round(n*100))<0.00001).optional(),
  purchase_price:z.number().finite().nonnegative().max(999999999).refine(n=>Math.abs(n*100-Math.round(n*100))<0.00001).optional(),
  mrp:z.number().finite().nonnegative().max(999999999).refine(n=>Math.abs(n*100-Math.round(n*100))<0.00001).optional(),
  wholesale_price:z.number().finite().nonnegative().max(999999999).refine(n=>Math.abs(n*100-Math.round(n*100))<0.00001).optional(),
  reorder_level:z.number().finite().nonnegative().max(999999999).refine(n=>Math.abs(n*1000-Math.round(n*1000))<0.00001).optional(),
  model_code:z.string().max(64).nullable().optional(),
  catalogue_notes:z.string().max(2000).nullable().optional(),
 }).strict().refine(v=>Object.keys(v).length>0,'Enter at least one change.'),
 reason:z.string().trim().min(3).max(1000),idempotencyKey:z.string().min(8).max(160),
});
export const requestProductVariantChange=createServerFn({method:'POST'}).middleware([requireSupabaseAuth]).inputValidator(productVariantChangeInput).handler(async({data,context})=>{
 const rpc=context.supabase.rpc as unknown as ApprovalRpc;
 const {data:requestId,error}=await rpc('request_product_variant_change',{_business_id:data.businessId,_variant_id:data.variantId,_proposed:data.proposed as Json,_reason:data.reason,_idempotency_key:data.idempotencyKey});
 if(error||typeof requestId!=='string')throw new Error(error?.message??'Variant approval request could not be created.');
 return {requestId};
});
export const listProductVariantRecordChangeRequests=createServerFn({method:'GET'}).middleware([requireSupabaseAuth]).inputValidator(tenantInput).handler(async({data,context})=>{
 const rpc=context.supabase.rpc as unknown as ApprovalRpc;
 const {data:rows,error}=await rpc('list_product_variant_record_change_requests',{_business_id:data.businessId});
 if(error)throw new Error('Product approval history could not be loaded.');
 return (rows??[]) as {request_id:string;source_record_id:string;operation:'edit';reason:string;source_snapshot:Record<string,unknown>;proposed_snapshot:Record<string,unknown>|null;requested_by:string;requested_at:string;decision:'pending'|'approved'|'rejected'|'withdrawn';decision_reason:string|null;decided_by:string|null;decided_at:string|null;execution_id:string|null;execution_outcome:'executed'|'failed'|'stale'|'blocked'|null;executed_at:string|null}[];
});
const productVariantDecisionInput=z.object({requestId:z.string().uuid(),decision:z.enum(['approved','rejected']),reason:z.string().trim().min(3).max(1000)});
export const decideProductVariantChange=createServerFn({method:'POST'}).middleware([requireSupabaseAuth]).inputValidator(productVariantDecisionInput).handler(async({data,context})=>{
 const rpc=context.supabase.rpc as unknown as ApprovalRpc;
 const {data:decisionId,error}=await rpc('decide_record_change_request',{_request_id:data.requestId,_decision:data.decision,_decision_reason:data.reason});
 if(error||typeof decisionId!=='string')throw new Error(error?.message??'Variant approval decision could not be recorded.');
 return {decisionId};
});
export const executeProductVariantChange=createServerFn({method:'POST'}).middleware([requireSupabaseAuth]).inputValidator(z.object({requestId:z.string().uuid(),idempotencyKey:z.string().min(8).max(160)})).handler(async({data,context})=>{
 const rpc=context.supabase.rpc as unknown as ApprovalRpc;
 const {data:executionId,error}=await rpc('execute_product_variant_change',{_request_id:data.requestId,_idempotency_key:data.idempotencyKey});
 if(error||typeof executionId!=='string')throw new Error(error?.message??'Approved variant change could not be executed.');
 return {executionId};
});
export const postStock = createServerFn({method:'POST'}).middleware([requireSupabaseAuth]).inputValidator(stockInput).handler(async ({data,context})=>{
 const {unitCost,...request}=data; const {data:id,error}=await context.supabase.rpc('post_stock_request',{_request:{...request,approvedUnitCost:unitCost}});
 if(error) throw new Error('Stock was not confirmed. Check access, available stock, active branches, and whether opening stock was already recorded. Retry unchanged input if the connection was interrupted.');return {id};
});

const countLineInput = z.object({
  variantId: z.string().uuid(),
  physicalQuantity: z.number().int().nonnegative().max(999999999).nullable(),
  costPrice: z.number().finite().nonnegative().max(999999999).refine(n => Math.abs(n * 100 - Math.round(n * 100)) < 0.00001).nullable().optional(),
  note: z.string().max(500).optional(),
});
const countDateInput = z.string().regex(/^\d{4}-\d{2}-\d{2}$/);
const createCountSessionInput = z.object({
  businessId: z.string().uuid(),
  branchId: z.string().uuid(),
  countDate: countDateInput,
  countedBy: z.string().trim().min(1).max(120),
  lines: z.array(countLineInput).max(10000),
});
const updateCountSessionInput = z.object({
  sessionId: z.string().uuid(),
  countDate: countDateInput,
  countedBy: z.string().trim().min(1).max(120),
  lines: z.array(countLineInput).max(10000),
});
const countSessionIdInput = z.object({ sessionId: z.string().uuid() });
const reviewCountSessionInput = z.object({
  sessionId: z.string().uuid(),
  decision: z.enum(['approved','rejected']),
  note: z.string().max(1000).optional(),
});

const countLinesToRpc = (lines: z.infer<typeof countLineInput>[]) => lines.map(line => ({
  variant_id: line.variantId,
  physical_quantity: line.physicalQuantity,
  cost_price: line.costPrice ?? null,
  note: line.note ?? null,
}));

export const createInventoryCountSession = createServerFn({method:'POST'}).middleware([requireSupabaseAuth]).inputValidator(createCountSessionInput).handler(async ({data,context}) => {
  const {data:sessionId,error} = await context.supabase.rpc('create_inventory_count_session', {
    _business_id:data.businessId,
    _branch_id:data.branchId,
    _count_date:data.countDate,
    _counted_by:data.countedBy,
    _lines:countLinesToRpc(data.lines),
  });
  if(error || !sessionId) throw new Error('Inventory count could not be saved. Check branch access and the entered quantities.');
  return {sessionId};
});

export const updateInventoryCountSession = createServerFn({method:'POST'}).middleware([requireSupabaseAuth]).inputValidator(updateCountSessionInput).handler(async ({data,context}) => {
  const {data:updated,error} = await context.supabase.rpc('update_inventory_count_session', {
    _session_id:data.sessionId,
    _count_date:data.countDate,
    _counted_by:data.countedBy,
    _lines:countLinesToRpc(data.lines),
  });
  if(error || updated !== true) throw new Error('Draft could not be updated. It may already have been submitted or reviewed.');
  return {ok:true};
});

export const listInventoryCountSessions = createServerFn({method:'GET'}).middleware([requireSupabaseAuth]).inputValidator(tenantInput).handler(async ({data,context}) => {
  const {data:sessions,error} = await context.supabase.rpc('list_inventory_count_sessions',{_business_id:data.businessId});
  if(error) throw new Error('Inventory count history could not be loaded.');
  return sessions ?? [];
});

export const readInventoryCountSession = createServerFn({method:'GET'}).middleware([requireSupabaseAuth]).inputValidator(countSessionIdInput).handler(async ({data,context}) => {
  const {data:session,error} = await context.supabase.rpc('read_inventory_count_session',{_session_id:data.sessionId});
  if(error || !session) throw new Error('Inventory count could not be opened.');
  return session;
});

export const submitInventoryCountSession = createServerFn({method:'POST'}).middleware([requireSupabaseAuth]).inputValidator(countSessionIdInput).handler(async ({data,context}) => {
  const {data:submitted,error} = await context.supabase.rpc('submit_inventory_count_session',{_session_id:data.sessionId});
  if(error || submitted !== true) throw new Error('Inventory count could not be submitted.');
  return {ok:true};
});


const countAdjustmentInput = z.object({ sessionId: z.string().uuid() });
type UntypedRpc = (fn: string, args: Record<string, unknown>) => Promise<{ data: Json; error: unknown }>;
const confirmCountAdjustmentInput = z.object({
  sessionId: z.string().uuid(),
  reason: z.string().trim().min(1).max(500),
});

export const readInventoryCountAdjustment = createServerFn({method:'GET'}).middleware([requireSupabaseAuth]).inputValidator(countAdjustmentInput).handler(async ({data,context}) => {
  const {data:adjustment,error} = await (context.supabase.rpc as unknown as UntypedRpc)('read_inventory_count_adjustment',{_session_id:data.sessionId});
  if(error) throw new Error('Stock adjustment proposal could not be loaded.');
  return adjustment;
});

export const prepareInventoryCountAdjustment = createServerFn({method:'POST'}).middleware([requireSupabaseAuth]).inputValidator(countAdjustmentInput).handler(async ({data,context}) => {
  const {data:adjustment,error} = await (context.supabase.rpc as unknown as UntypedRpc)('prepare_inventory_count_adjustment',{_session_id:data.sessionId});
  if(error || !adjustment) throw new Error('Stock adjustment proposal could not be prepared. Confirm the count is approved and you have Branch Manager or Administrator approval access.');
  return adjustment;
});

export const confirmInventoryCountAdjustment = createServerFn({method:'POST'}).middleware([requireSupabaseAuth]).inputValidator(confirmCountAdjustmentInput).handler(async ({data,context}) => {
  const {data:adjustment,error} = await (context.supabase.rpc as unknown as UntypedRpc)('confirm_inventory_count_adjustment',{
    _session_id:data.sessionId,
    _reason:data.reason,
  });
  if(error || !adjustment) throw new Error('Stock adjustment was not posted. Stock may have changed; refresh the proposal and check its status.');
  return adjustment;
});

export const reviewInventoryCountSession = createServerFn({method:'POST'}).middleware([requireSupabaseAuth]).inputValidator(reviewCountSessionInput).handler(async ({data,context}) => {
  const {data:reviewed,error} = await context.supabase.rpc('review_inventory_count_session',{
    _session_id:data.sessionId,
    _decision:data.decision,
    ...(data.note===undefined?{}:{_note:data.note}),
  });
  if(error || reviewed !== true) throw new Error('Inventory count review could not be saved. The reviewer must be a different authorized Branch Manager or Administrator.');
  return {ok:true};
});
