import {createServerFn} from '@tanstack/react-start';
import {z} from 'zod';
import {requireSupabaseAuth} from '@/integrations/supabase/auth-middleware';
import {tenantInput} from './business-schemas';
import {quotationInput,creditInput,paymentSettingsInput} from './sales-cash-flow';
export const getQuotations=createServerFn({method:'GET'}).middleware([requireSupabaseAuth]).inputValidator(tenantInput).handler(async({data,context})=>{
 const {data:member,error}=await context.supabase.rpc('is_business_member',{_business_id:data.businessId});if(error||!member)throw new Error('Business access required.');
 const rows=[];for(let offset=0;;offset+=1000){const r=await context.supabase.from('quotations').select('*').eq('business_id',data.businessId).order('created_at',{ascending:false}).order('id').range(offset,offset+999);if(r.error)throw new Error('Quotations could not be loaded.');rows.push(...(r.data??[]));if((r.data?.length??0)<1000)break;}return rows;
});
export const saveQuotation=createServerFn({method:'POST'}).middleware([requireSupabaseAuth]).inputValidator(quotationInput).handler(async({data,context})=>{const r=await context.supabase.rpc('save_quotation',{_request:data});if(r.error)throw new Error(r.error.message);return {id:r.data};});
const quotationChangeInput=z.object({request:quotationInput,reason:z.string().trim().min(3).max(1000),idempotencyKey:z.string().min(8).max(160)});
export const requestQuotationChange=createServerFn({method:'POST'}).middleware([requireSupabaseAuth]).inputValidator(quotationChangeInput).handler(async({data,context})=>{
 const rpc=context.supabase.rpc as unknown as (name:string,args:Record<string,unknown>)=>Promise<{data:unknown;error:{message:string}|null}>;
 const r=await rpc('request_quotation_record_change',{_business_id:data.request.businessId,_quotation_id:data.request.id,_proposed:data.request,_reason:data.reason,_idempotency_key:data.idempotencyKey});
 if(r.error||typeof r.data!=='string')throw new Error(r.error?.message??'Quotation approval request could not be created.');
 return {requestId:r.data};
});
export const listQuotationRecordChangeRequests=createServerFn({method:'GET'}).middleware([requireSupabaseAuth]).inputValidator(tenantInput).handler(async({data,context})=>{
 const rpc=context.supabase.rpc as unknown as (name:string,args:Record<string,unknown>)=>Promise<{data:unknown;error:{message:string}|null}>;
 const r=await rpc('list_quotation_record_change_requests',{_business_id:data.businessId});
 if(r.error)throw new Error('Quotation approval requests could not be loaded.');
 return (r.data??[]) as {request_id:string;source_record_id:string;operation:'edit';reason:string;source_snapshot:Record<string,unknown>;proposed_snapshot:Record<string,unknown>;requested_by:string;requested_at:string;decision:'pending'|'approved'|'rejected'|'withdrawn';decision_reason:string|null;decided_by:string|null;decided_at:string|null;execution_id:string|null;execution_outcome:'executed'|'failed'|'stale'|'blocked'|null;executed_at:string|null}[];
});
const quotationDecisionInput=z.object({requestId:z.string().uuid(),decision:z.enum(['approved','rejected']),reason:z.string().trim().min(3).max(1000)});
export const decideQuotationRecordChange=createServerFn({method:'POST'}).middleware([requireSupabaseAuth]).inputValidator(quotationDecisionInput).handler(async({data,context})=>{
 const rpc=context.supabase.rpc as unknown as (name:string,args:Record<string,unknown>)=>Promise<{data:unknown;error:{message:string}|null}>;
 const r=await rpc('decide_record_change_request',{_request_id:data.requestId,_decision:data.decision,_decision_reason:data.reason});
 if(r.error||typeof r.data!=='string')throw new Error(r.error?.message??'Quotation decision could not be recorded.');
 return {decisionId:r.data};
});
export const executeQuotationRecordChange=createServerFn({method:'POST'}).middleware([requireSupabaseAuth]).inputValidator(z.object({requestId:z.string().uuid(),idempotencyKey:z.string().min(8).max(160)})).handler(async({data,context})=>{
 const rpc=context.supabase.rpc as unknown as (name:string,args:Record<string,unknown>)=>Promise<{data:unknown;error:{message:string}|null}>;
 const r=await rpc('execute_quotation_record_change',{_request_id:data.requestId,_idempotency_key:data.idempotencyKey});
 if(r.error||typeof r.data!=='string')throw new Error(r.error?.message??'Approved quotation change could not be executed.');
 return {executionId:r.data};
});
export const convertQuotation=createServerFn({method:'POST'}).middleware([requireSupabaseAuth]).inputValidator(z.object({businessId:z.string().uuid(),id:z.string().uuid(),periodId:z.string().uuid(),date:z.string().regex(/^\d{4}-\d{2}-\d{2}$/)})).handler(async({data,context})=>{const r=await context.supabase.rpc('convert_quotation',{_business:data.businessId,_id:data.id,_period:data.periodId,_date:data.date});if(r.error)throw new Error(r.error.message);return {id:r.data};});
export const saveCreditLimit=createServerFn({method:'POST'}).middleware([requireSupabaseAuth]).inputValidator(creditInput).handler(async({data,context})=>{const rpc=context.supabase.rpc as unknown as (name:string,args:Record<string,unknown>)=>Promise<{data:unknown;error:{message:string}|null}>;const r=await rpc('request_party_record_change',{_business_id:data.businessId,_party_id:data.partyId,_operation:'edit',_proposed:{credit_limit:data.limit},_reason:data.reason,_idempotency_key:data.idempotencyKey});if(r.error||typeof r.data!=='string')throw new Error(r.error?.message??'Credit-limit approval request could not be created.');return {requestId:r.data};});
export const getPaymentQr=createServerFn({method:'GET'}).middleware([requireSupabaseAuth]).inputValidator(tenantInput).handler(async({data,context})=>{const r=await context.supabase.from('business_settings').select('payment_qr_path,payment_provider,payment_payee,payment_instructions').eq('business_id',data.businessId).single();if(r.error)throw new Error('Payment QR settings could not be loaded.');let url:string|null=null;if(r.data.payment_qr_path){const signed=await context.supabase.storage.from('payment-qr').createSignedUrl(r.data.payment_qr_path,3600);if(signed.error)throw new Error('Payment QR image could not be loaded.');url=signed.data.signedUrl;}return {url,provider:r.data.payment_provider,payee:r.data.payment_payee,instructions:r.data.payment_instructions};});
export const savePaymentQr=createServerFn({method:'POST'}).middleware([requireSupabaseAuth]).inputValidator(paymentSettingsInput).handler(async({data,context})=>{const a=await context.supabase.rpc('has_business_role',{_business_id:data.businessId,_min_role:'admin'});if(a.error||!a.data)throw new Error('Administrator required.');if(data.path){if(!data.path.startsWith(data.businessId+'/')||data.path.includes('..')||!/\.(png|jpe?g)$/i.test(data.path))throw new Error('Invalid QR image path.');const f=await context.supabase.storage.from('payment-qr').download(data.path);if(f.error)throw new Error('Upload the QR image first.');const bytes=new Uint8Array(await f.data.slice(0,8).arrayBuffer());if(!(bytes[0]===137&&bytes[1]===80&&bytes[2]===78&&bytes[3]===71)&&!(bytes[0]===255&&bytes[1]===216&&bytes[2]===255))throw new Error('QR image must be PNG or JPG.');if(f.data.size>2*1024*1024)throw new Error('QR image must be under 2 MB.');}
 const r=await context.supabase.from('business_settings').update({payment_qr_path:data.path,payment_provider:data.provider,payment_payee:data.payee,payment_instructions:data.instructions}).eq('business_id',data.businessId).select('business_id').single();if(r.error)throw new Error('Payment QR settings could not be saved.');return {ok:true};});