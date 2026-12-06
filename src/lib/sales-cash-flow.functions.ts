import {createServerFn} from '@tanstack/react-start';
import {z} from 'zod';
import {requireSupabaseAuth} from '@/integrations/supabase/auth-middleware';
import {tenantInput} from './business-schemas';
import {quotationInput,creditInput,paymentSettingsInput} from './sales-cash-flow';
export const getQuotations=createServerFn({method:'GET'}).middleware([requireSupabaseAuth]).inputValidator(tenantInput).handler(async({data,context})=>{
 const {data:member,error}=await context.supabase.rpc('is_business_member',{_business_id:data.businessId});if(error||!member)throw new Error('Business access required.');
 const rows=[];for(let offset=0;;offset+=1000){const r=await context.supabase.from('quotations').select('*').eq('business_id',data.businessId).order('created_at',{ascending:false}).order('id').range(offset,offset+999);if(r.error)throw new Error('Quotations could not be loaded.');rows.push(...(r.data??[]));if((r.data?.length??0)<1000)break;}return rows;
});
export const saveQuotation=createServerFn({method:'POST'}).middleware([requireSupabaseAuth]).inputValidator(quotationInput).handler(async({data,context})=>{
 const existing=await context.supabase.from('quotations').select('id').eq('business_id',data.businessId).eq('id',data.id).maybeSingle();
 if(existing.error)throw new Error('Quotation could not be verified before saving.');
 if(existing.data)throw new Error('Existing quotations must be submitted for approval with a reason.');
 const r=await context.supabase.rpc('save_quotation',{_request:data});
 if(r.error)throw new Error(r.error.message);
 return {id:r.data};
});
const quotationChangeInput=z.object({request:quotationInput,reason:z.string().trim().min(3).max(1000),idempotencyKey:z.string().min(8).max(160)});
export const requestQuotationChange=createServerFn({method:'POST'}).middleware([requireSupabaseAuth]).inputValidator(quotationChangeInput).handler(async({data,context})=>{
 const rpc=context.supabase.rpc as unknown as (name:string,args:Record<string,unknown>)=>Promise<{data:unknown;error:{message:string}|null}>;
 const r=await rpc('request_quotation_record_change',{_business_id:data.request.businessId,_quotation_id:data.request.id,_proposed:data.request,_reason:data.reason,_idempotency_key:data.idempotencyKey});
 if(r.error?.message==='Quotation approval action is not active or its mapping is invalid'){
  const legacy=await rpc('save_quotation',{_request:data.request});
  if(legacy.error||typeof legacy.data!=='string')throw new Error(legacy.error?.message??'Quotation could not be saved.');
  return {status:'legacy_saved' as const,id:legacy.data};
 }
 if(r.error||typeof r.data!=='string')throw new Error(r.error?.message??'Quotation approval request could not be created.');
 return {status:'requested' as const,requestId:r.data};
});
export const convertQuotation=createServerFn({method:'POST'}).middleware([requireSupabaseAuth]).inputValidator(z.object({businessId:z.string().uuid(),id:z.string().uuid(),periodId:z.string().uuid(),date:z.string().regex(/^\d{4}-\d{2}-\d{2}$/)})).handler(async({data,context})=>{const r=await context.supabase.rpc('convert_quotation',{_business:data.businessId,_id:data.id,_period:data.periodId,_date:data.date});if(r.error)throw new Error(r.error.message);return {id:r.data};});
export const saveCreditLimit=createServerFn({method:'POST'}).middleware([requireSupabaseAuth]).inputValidator(creditInput).handler(async({data,context})=>{
 const rpc=context.supabase.rpc as unknown as (name:string,args:Record<string,unknown>)=>Promise<{data:unknown;error:{message:string}|null}>;
 const r=await rpc('request_party_record_change',{_business_id:data.businessId,_party_id:data.partyId,_operation:'edit',_proposed:{credit_limit:data.limit},_reason:data.reason,_idempotency_key:data.idempotencyKey});
 if(r.error?.message==='Party approval action is not active'){
  const permission=await rpc('has_permission',{_business:data.businessId,_perm:'customers.edit'});
  if(permission.error||!permission.data)throw new Error('Customer edit permission is required for the temporary rollout path.');
  const {data:updated,error:updateError}=await context.supabase.from('parties').update({credit_limit:data.limit})
    .eq('business_id',data.businessId).eq('id',data.partyId).eq('kind','customer').select('id').maybeSingle();
  if(updateError||!updated)throw new Error(updateError?.message??'Credit limit could not be updated.');
  return {status:'legacy_saved' as const};
 }
 if(r.error||typeof r.data!=='string')throw new Error(r.error?.message??'Credit-limit approval request could not be created.');
 return {status:'requested' as const,requestId:r.data};
});
export const getPaymentQr=createServerFn({method:'GET'}).middleware([requireSupabaseAuth]).inputValidator(tenantInput).handler(async({data,context})=>{const r=await context.supabase.from('business_settings').select('payment_qr_path,payment_provider,payment_payee,payment_instructions').eq('business_id',data.businessId).single();if(r.error)throw new Error('Payment QR settings could not be loaded.');let url:string|null=null;if(r.data.payment_qr_path){const signed=await context.supabase.storage.from('payment-qr').createSignedUrl(r.data.payment_qr_path,3600);if(signed.error)throw new Error('Payment QR image could not be loaded.');url=signed.data.signedUrl;}return {url,provider:r.data.payment_provider,payee:r.data.payment_payee,instructions:r.data.payment_instructions};});
export const savePaymentQr=createServerFn({method:'POST'}).middleware([requireSupabaseAuth]).inputValidator(paymentSettingsInput).handler(async({data,context})=>{const a=await context.supabase.rpc('has_business_role',{_business_id:data.businessId,_min_role:'admin'});if(a.error||!a.data)throw new Error('Administrator required.');if(data.path){if(!data.path.startsWith(data.businessId+'/')||data.path.includes('..')||!/\.(png|jpe?g)$/i.test(data.path))throw new Error('Invalid QR image path.');const f=await context.supabase.storage.from('payment-qr').download(data.path);if(f.error)throw new Error('Upload the QR image first.');const bytes=new Uint8Array(await f.data.slice(0,8).arrayBuffer());if(!(bytes[0]===137&&bytes[1]===80&&bytes[2]===78&&bytes[3]===71)&&!(bytes[0]===255&&bytes[1]===216&&bytes[2]===255))throw new Error('QR image must be PNG or JPG.');if(f.data.size>2*1024*1024)throw new Error('QR image must be under 2 MB.');}
 const r=await context.supabase.from('business_settings').update({payment_qr_path:data.path,payment_provider:data.provider,payment_payee:data.payee,payment_instructions:data.instructions}).eq('business_id',data.businessId).select('business_id').single();if(r.error)throw new Error('Payment QR settings could not be saved.');return {ok:true};});