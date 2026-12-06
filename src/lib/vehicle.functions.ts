import { createServerFn } from '@tanstack/react-start';
import { z } from 'zod';
import type { SupabaseClient } from '@supabase/supabase-js';
import { requireSupabaseAuth } from '@/integrations/supabase/auth-middleware';

// Vehicle Management is business-scoped and relies on the existing expenses.*
// permission ceiling plus database RLS. No client-supplied actor IDs are trusted.
const db = (client: SupabaseClient) => client;
const businessInput = z.object({ businessId: z.string().uuid() });
const id = z.string().uuid();
const day = z.string().regex(/^\d{4}-\d{2}-\d{2}$/);
const money = z.number().finite().min(0).max(999999999);
const fail = (message: string, error?: { code?: string; message?: string }) => {
  if (error) console.error(message, error.code, error.message);
  throw new Error(message);
};

async function loadAllVehicleActivity(client: SupabaseClient, businessId: string) {
  const rows: Array<{id:string;vehicle_id:string;driver_id:string|null;activity_type:string;activity_date:string;odometer:number|null;trip_start_odometer:number|null;trip_end_odometer:number|null;trip_origin:string|null;trip_destination:string|null;trip_purpose:string|null;trip_distance_km:number|null;quantity:number|null;unit_rate:number|null;amount:number;location:string|null;description:string|null;updated_at:string;record_status:'active'|'voided';voided_at:string|null;voided_by:string|null}> = [];
  let offset = 0;
  while (true) {
    const { data, error } = await client.from('vehicle_activity_logs')
      .select('id,vehicle_id,driver_id,activity_type,activity_date,odometer,trip_start_odometer,trip_end_odometer,trip_origin,trip_destination,trip_purpose,trip_distance_km,quantity,unit_rate,amount,location,description,updated_at,record_status,voided_at,voided_by')
      .eq('business_id', businessId).order('activity_date', { ascending: false }).range(offset, offset + 999);
    if (error) return { data: null, error };
    rows.push(...(data ?? []));
    if (!data || data.length < 1000) break;
    offset += 1000;
  }
  return { data: rows, error: null };
}

export const getVehicleWorkspace = createServerFn({ method: 'GET' })
  .middleware([requireSupabaseAuth]).inputValidator(businessInput)
  .handler(async ({ data, context }) => {
    const [branches, vehicles, drivers, logs, loans, payments, accountingLinks, loanAccountingLinks, serviceSchedules, postingRole] = await Promise.all([
      db(context.supabase).from('branches').select('id,name').eq('business_id',data.businessId).eq('is_active',true).order('name'),
      db(context.supabase).from('vehicle_records').select('id,branch_id,registration_number,make_model,vehicle_type,energy_type,purchase_date,opening_odometer,current_odometer,status,notes,created_at').eq('business_id',data.businessId).order('registration_number'),
      db(context.supabase).from('vehicle_drivers').select('id,full_name,phone,licence_number,licence_expiry,notes,status').eq('business_id',data.businessId).order('full_name'),
      loadAllVehicleActivity(context.supabase,data.businessId),
      db(context.supabase).from('vehicle_loans').select('id,vehicle_id,lender,loan_reference,principal,annual_interest_rate,start_date,emi_amount,next_due_date,status,notes,disbursement_method,disbursement_account_id,disbursement_voucher_id,updated_at,voided_at,voided_by').eq('business_id',data.businessId).order('start_date',{ascending:false}),
      db(context.supabase).from('vehicle_loan_payments').select('id,loan_id,payment_date,amount,principal_component,interest_component,reference,notes,updated_at,record_status,voided_at,voided_by').eq('business_id',data.businessId).order('payment_date',{ascending:false}).limit(300),
      db(context.supabase).from('vehicle_accounting_links').select('activity_id,voucher_id').eq('business_id',data.businessId),
      db(context.supabase).from('vehicle_loan_accounting_links').select('source_kind,source_id,voucher_id,payment_account_id').eq('business_id',data.businessId),
      db(context.supabase).from('vehicle_service_schedules').select('id,vehicle_id,branch_id,service_name,last_service_date,last_service_odometer,due_date,due_odometer,interval_days,interval_km,notes,status,created_at,updated_at').eq('business_id',data.businessId).order('created_at',{ascending:false}),
      db(context.supabase).rpc('has_business_role',{_business_id:data.businessId,_min_role:'accountant'}),
    ]);
    const error = [branches,vehicles,drivers,logs,loans,payments,accountingLinks,loanAccountingLinks,serviceSchedules].find(x=>x.error);
    if (error?.error) fail('Vehicle Management data could not be loaded. Check your business permissions.',error.error);
    const [approvalResult,financialApprovalResult,serviceApprovalResult]=await Promise.all([
      context.supabase.rpc('list_vehicle_record_change_requests',{_business_id:data.businessId}),
      context.supabase.rpc('list_vehicle_financial_record_change_requests',{_business_id:data.businessId}),\n      context.supabase.rpc('list_vehicle_service_schedule_change_requests',{_business_id:data.businessId}),
    ]);
    if(approvalResult.error)fail('Vehicle approval requests could not be loaded. Check vehicle view access.',approvalResult.error);
    if(financialApprovalResult.error)fail('Vehicle financial approval requests could not be loaded. Check vehicle view access.',financialApprovalResult.error);\n    if(serviceApprovalResult.error)fail('Vehicle service reminder approval requests could not be loaded. Check vehicle view access.',serviceApprovalResult.error);
    const accountResult=postingRole.data===true?await context.supabase.rpc('account_balances',{_business:data.businessId}):null;
    if(accountResult?.error)fail('Payment accounts could not be loaded for vehicle posting.',accountResult.error);
    return { userId:context.userId, branches:branches.data??[], vehicles:vehicles.data??[], drivers:drivers.data??[], logs:logs.data??[], loans:loans.data??[], payments:payments.data??[], accountingLinks:accountingLinks.data??[], loanAccountingLinks:loanAccountingLinks.data??[], serviceSchedules:serviceSchedules.data??[], approvalRequests:approvalResult.data??[], financialApprovalRequests:financialApprovalResult.data??[], serviceApprovalRequests:serviceApprovalResult.data??[], canPostAccounting:postingRole.data===true, paymentAccounts:accountResult?.data?.accounts??[] };
  });

const vehicleInput = z.object({
  businessId:id, branchId:id, registrationNumber:z.string().trim().min(2).max(30),
  makeModel:z.string().trim().min(1).max(120), vehicleType:z.enum(['car','motorcycle','scooter','van','pickup','truck','other']),
  energyType:z.enum(['petrol','diesel','electric','hybrid','cng','other']), purchaseDate:day.nullable().optional(),
  openingOdometer:z.number().finite().min(0).max(99999999), currentOdometer:z.number().finite().min(0).max(99999999),
  status:z.enum(['active','maintenance','inactive','sold']), notes:z.string().max(1000).nullable().optional(),
}).refine(v=>v.currentOdometer>=v.openingOdometer,{message:'Current odometer cannot be below opening odometer.'});
export const saveVehicle = createServerFn({method:'POST'}).middleware([requireSupabaseAuth]).inputValidator(vehicleInput)
.handler(async({data,context})=>{
  const payload={business_id:data.businessId,branch_id:data.branchId,registration_number:data.registrationNumber,make_model:data.makeModel,vehicle_type:data.vehicleType,energy_type:data.energyType,purchase_date:data.purchaseDate||null,opening_odometer:data.openingOdometer,current_odometer:data.currentOdometer,status:data.status,notes:data.notes||null};
  const {data:row,error}=await db(context.supabase).from('vehicle_records').insert({...payload,created_by:context.userId}).select('id').single();
  if(error||!row)fail('Vehicle could not be saved. Check create permission and registration number.',error??undefined);return{id:row.id as string};
});

const driverInput=z.object({businessId:id,fullName:z.string().trim().min(1).max(120),phone:z.string().max(30).nullable().optional(),licenceNumber:z.string().max(60).nullable().optional(),licenceExpiry:day.nullable().optional(),notes:z.string().max(1000).nullable().optional()});
export const saveVehicleDriver=createServerFn({method:'POST'}).middleware([requireSupabaseAuth]).inputValidator(driverInput)
.handler(async({data,context})=>{const {data:row,error}=await db(context.supabase).from('vehicle_drivers').insert({business_id:data.businessId,full_name:data.fullName,phone:data.phone||null,licence_number:data.licenceNumber||null,licence_expiry:data.licenceExpiry||null,notes:data.notes||null,created_by:context.userId}).select('id').single();if(error||!row)fail('Driver could not be saved.',error??undefined);return{id:row.id as string};});

const activityInput=z.object({
 businessId:id,vehicleId:id,driverId:id.nullable().optional(),
 activityType:z.enum(['trip','income','fuel','charging','service','repair','other']),activityDate:day,
 odometer:z.number().finite().min(0).nullable().optional(),
 quantity:z.number().finite().min(0).nullable().optional(),unitRate:money.nullable().optional(),amount:money,
 location:z.string().max(160).nullable().optional(),description:z.string().max(1000).nullable().optional(),
 tripStartOdometer:z.number().finite().min(0).nullable().optional(),
 tripEndOdometer:z.number().finite().min(0).nullable().optional(),
 tripOrigin:z.string().trim().min(1).max(160).nullable().optional(),
 tripDestination:z.string().trim().min(1).max(160).nullable().optional(),
 tripPurpose:z.string().trim().min(1).max(1000).nullable().optional(),
}).superRefine((value,ctx)=>{
 const tripFields=[value.tripStartOdometer,value.tripEndOdometer,value.tripOrigin,value.tripDestination,value.tripPurpose];
 if(value.activityType==='trip'){
  if(value.tripStartOdometer==null)ctx.addIssue({code:'custom',path:['tripStartOdometer'],message:'Trip start odometer is required.'});
  if(value.tripEndOdometer==null)ctx.addIssue({code:'custom',path:['tripEndOdometer'],message:'Trip end odometer is required.'});
  if(value.tripStartOdometer!=null&&value.tripEndOdometer!=null&&value.tripEndOdometer<value.tripStartOdometer)ctx.addIssue({code:'custom',path:['tripEndOdometer'],message:'Trip end odometer cannot be below the start reading.'});
  if(!value.tripOrigin?.trim())ctx.addIssue({code:'custom',path:['tripOrigin'],message:'Trip origin is required.'});
  if(!value.tripDestination?.trim())ctx.addIssue({code:'custom',path:['tripDestination'],message:'Trip destination is required.'});
  if(!value.tripPurpose?.trim())ctx.addIssue({code:'custom',path:['tripPurpose'],message:'Trip purpose is required.'});
 }else if(tripFields.some(field=>field!==undefined&&field!==null)){
  ctx.addIssue({code:'custom',path:['activityType'],message:'Trip details can only be supplied for trip activity records.'});
 }
});
export const saveVehicleActivity=createServerFn({method:'POST'}).middleware([requireSupabaseAuth]).inputValidator(activityInput)
.handler(async({data,context})=>{
 const isTrip=data.activityType==='trip';
 const {data:row,error}=await db(context.supabase).from('vehicle_activity_logs').insert({
  business_id:data.businessId,vehicle_id:data.vehicleId,driver_id:data.driverId||null,
  activity_type:data.activityType,activity_date:data.activityDate,
  odometer:isTrip?data.tripEndOdometer!:data.odometer??null,
  trip_start_odometer:isTrip?data.tripStartOdometer!:null,
  trip_end_odometer:isTrip?data.tripEndOdometer!:null,
  trip_origin:isTrip?data.tripOrigin!:null,trip_destination:isTrip?data.tripDestination!:null,
  trip_purpose:isTrip?data.tripPurpose!:null,
  quantity:data.quantity??null,unit_rate:data.unitRate??null,amount:data.amount,
  location:isTrip?data.tripDestination:data.location||null,
  description:isTrip?data.tripPurpose:data.description||null,
  created_by:context.userId,
 }).select('id').single();
 if(error||!row)fail('Vehicle activity could not be saved.',error??undefined);
 return{id:row.id as string};
});

const loanInput=z.object({businessId:id,vehicleId:id,lender:z.string().trim().min(1).max(120),loanReference:z.string().max(80).nullable().optional(),principal:z.number().finite().positive().max(999999999),annualInterestRate:z.number().finite().min(0).max(100),startDate:day,emiAmount:z.number().finite().positive().max(999999999),nextDueDate:day.nullable().optional(),disbursementMethod:z.enum(['business_account','direct_to_seller']),disbursementAccountId:id.nullable().optional(),notes:z.string().max(1000).nullable().optional()}).refine(v=>v.disbursementMethod==='business_account'?!!v.disbursementAccountId:!v.disbursementAccountId,{message:'Select a payment account only when the lender credited the business account.'});
export const saveVehicleLoan=createServerFn({method:'POST'}).middleware([requireSupabaseAuth]).inputValidator(loanInput)
.handler(async({data,context})=>{const {data:row,error}=await db(context.supabase).from('vehicle_loans').insert({business_id:data.businessId,vehicle_id:data.vehicleId,lender:data.lender,loan_reference:data.loanReference||null,principal:data.principal,annual_interest_rate:data.annualInterestRate,start_date:data.startDate,emi_amount:data.emiAmount,next_due_date:data.nextDueDate||null,disbursement_method:data.disbursementMethod,disbursement_account_id:data.disbursementAccountId||null,notes:data.notes||null,created_by:context.userId}).select('id').single();if(error||!row)fail('Vehicle loan could not be saved.',error??undefined);return{id:row.id as string};});

const paymentInput=z.object({businessId:id,loanId:id,paymentDate:day,amount:z.number().finite().positive().max(999999999),principalComponent:money.nullable().optional(),interestComponent:money.nullable().optional(),reference:z.string().max(100).nullable().optional(),notes:z.string().max(500).nullable().optional()}).refine(v=>v.principalComponent==null||v.interestComponent==null||Math.round((v.principalComponent+v.interestComponent)*100)===Math.round(v.amount*100),{message:'Principal and interest components must equal the payment.'});
export const recordVehicleLoanPayment=createServerFn({method:'POST'}).middleware([requireSupabaseAuth]).inputValidator(paymentInput)
.handler(async({data,context})=>{const {data:row,error}=await db(context.supabase).from('vehicle_loan_payments').insert({business_id:data.businessId,loan_id:data.loanId,payment_date:data.paymentDate,amount:data.amount,principal_component:data.principalComponent??null,interest_component:data.interestComponent??null,reference:data.reference||null,notes:data.notes||null,created_by:context.userId}).select('id').single();if(error||!row)fail('Loan payment could not be recorded.',error??undefined);return{id:row.id as string};});

const postActivityVoucherInput=z.object({businessId:id,activityId:id,paymentAccountId:id});
export const postVehicleActivityVoucher=createServerFn({method:'POST'}).middleware([requireSupabaseAuth]).inputValidator(postActivityVoucherInput)
.handler(async({data,context})=>{
  const {data:voucherId,error}=await context.supabase.rpc('post_vehicle_activity_voucher',{
    _business_id:data.businessId,_activity_id:data.activityId,_account_id:data.paymentAccountId
  });
  if(error||!voucherId)fail('Vehicle activity could not be posted to accounting. Check accountant authority, branch access and the open financial period.',error??undefined);
  return {voucherId:voucherId as string};
});

const loanDisbursementInput=z.object({businessId:id,loanId:id});
export const postVehicleLoanDisbursement=createServerFn({method:'POST'}).middleware([requireSupabaseAuth]).inputValidator(loanDisbursementInput)
.handler(async({data,context})=>{const {data:voucherId,error}=await context.supabase.rpc('post_vehicle_loan_disbursement',{_business_id:data.businessId,_loan_id:data.loanId});if(error||!voucherId)fail('Vehicle loan disbursement could not be posted. Check accountant authority and the open financial period.',error??undefined);return{voucherId:voucherId as string};});

const postLoanPaymentInput=z.object({businessId:id,paymentId:id,paymentAccountId:id});
export const postVehicleLoanEmiVoucher=createServerFn({method:'POST'}).middleware([requireSupabaseAuth]).inputValidator(postLoanPaymentInput)
.handler(async({data,context})=>{const {data:voucherId,error}=await context.supabase.rpc('post_vehicle_loan_emi_voucher',{_business_id:data.businessId,_payment_id:data.paymentId,_account_id:data.paymentAccountId});if(error||!voucherId)fail('Vehicle EMI could not be posted. Confirm the loan disbursement, principal/interest split, payment account and open period.',error??undefined);return{voucherId:voucherId as string};});

const vehicleChangeInput=z.object({
  businessId:id,recordKind:z.enum(['vehicle','driver']),recordId:id,
  operation:z.enum(['edit','delete']),proposed:z.record(z.unknown()).nullable(),
  reason:z.string().trim().min(3).max(1000),idempotencyKey:z.string().min(8).max(160),
});
export const requestVehicleRecordChange=createServerFn({method:'POST'}).middleware([requireSupabaseAuth]).inputValidator(vehicleChangeInput)
.handler(async({data,context})=>{
  const {data:requestId,error}=await context.supabase.rpc('request_vehicle_record_change',{
    _business_id:data.businessId,_record_kind:data.recordKind,_record_id:data.recordId,
    _operation:data.operation,_proposed:data.proposed,_reason:data.reason,_idempotency_key:data.idempotencyKey,
  });
  if(error||!requestId)fail('Vehicle change request could not be submitted. Check approval permissions and source version.',error??undefined);
  return {requestId:requestId as string};
});

const decisionInput=z.object({requestId:id,decision:z.enum(['approved','rejected','withdrawn']),reason:z.string().trim().min(3).max(1000)});
export const decideVehicleRecordChange=createServerFn({method:'POST'}).middleware([requireSupabaseAuth]).inputValidator(decisionInput)
.handler(async({data,context})=>{
  const {data:decisionId,error}=await context.supabase.rpc('decide_record_change_request',{
    _request_id:data.requestId,_decision:data.decision,_decision_reason:data.reason,
  });
  if(error||!decisionId)fail('Vehicle change decision could not be recorded. Confirm independent reviewer authority.',error??undefined);
  return {decisionId:decisionId as string};
});

const executeVehicleChangeInput=z.object({requestId:id,idempotencyKey:z.string().min(8).max(160)});
export const executeVehicleRecordChange=createServerFn({method:'POST'}).middleware([requireSupabaseAuth]).inputValidator(executeVehicleChangeInput)
.handler(async({data,context})=>{
  const {data:executionId,error}=await context.supabase.rpc('execute_vehicle_record_change',{
    _request_id:data.requestId,_idempotency_key:data.idempotencyKey,
  });
  if(error||!executionId)fail('Approved vehicle change could not be executed. Check current authority and source version.',error??undefined);
  return {executionId:executionId as string};
});

const vehicleFinancialChangeInput=z.object({
  businessId:id,recordKind:z.enum(['activity','loan','emi']),recordId:id,
  operation:z.enum(['edit','delete']),proposed:z.record(z.unknown()).nullable(),
  reason:z.string().trim().min(3).max(1000),idempotencyKey:z.string().min(8).max(160),
});
export const requestVehicleFinancialRecordChange=createServerFn({method:'POST'})
  .middleware([requireSupabaseAuth]).inputValidator(vehicleFinancialChangeInput)
  .handler(async({data,context})=>{
    const {data:requestId,error}=await context.supabase.rpc('request_vehicle_financial_record_change',{
      _business_id:data.businessId,_record_kind:data.recordKind,_record_id:data.recordId,
      _operation:data.operation,_proposed:data.proposed,_reason:data.reason,_idempotency_key:data.idempotencyKey,
    });
    if(error||!requestId)fail('Vehicle financial change request could not be submitted. Posted vouchers require the reversal/replacement workflow.',error??undefined);
    return {requestId:requestId as string};
  });

const executeVehicleFinancialChangeInput=z.object({requestId:id,idempotencyKey:z.string().min(8).max(160)});
export const executeVehicleFinancialRecordChange=createServerFn({method:'POST'})
  .middleware([requireSupabaseAuth]).inputValidator(executeVehicleFinancialChangeInput)
  .handler(async({data,context})=>{
    const {data:executionId,error}=await context.supabase.rpc('execute_vehicle_financial_record_change',{
      _request_id:data.requestId,_idempotency_key:data.idempotencyKey,
    });
    if(error||!executionId)fail('Approved vehicle financial change could not be executed. Verify that the source is unposted and unchanged.',error??undefined);
    return {executionId:executionId as string};
  });

const serviceScheduleInput=z.object({
  businessId:id,vehicleId:id,serviceName:z.string().trim().min(2).max(80),
  lastServiceDate:day.nullable().optional(),lastServiceOdometer:z.number().finite().min(0).max(99999999).nullable().optional(),
  dueDate:day.nullable().optional(),dueOdometer:z.number().finite().min(0).max(99999999).nullable().optional(),
  intervalDays:z.number().int().min(1).max(3650).nullable().optional(),
  intervalKm:z.number().finite().min(1).max(1000000).nullable().optional(),notes:z.string().max(1000).nullable().optional(),
}).refine(v=>!!v.dueDate||v.dueOdometer!=null||(!!v.lastServiceDate&&!!v.intervalDays)||(v.lastServiceOdometer!=null&&!!v.intervalKm),{message:'Set a due date/odometer or provide a last-service reading and interval.'});
export const saveVehicleServiceSchedule=createServerFn({method:'POST'})
  .middleware([requireSupabaseAuth]).inputValidator(serviceScheduleInput)
  .handler(async({data,context})=>{
    const {data:vehicle,error:vehicleError}=await context.supabase.from('vehicle_records')
      .select('branch_id').eq('business_id',data.businessId).eq('id',data.vehicleId).maybeSingle();
    if(vehicleError||!vehicle)fail('Vehicle not found or not accessible.',vehicleError??undefined);
    const calculatedDueDate=data.dueDate||(data.lastServiceDate&&data.intervalDays?(()=>{const date=new Date(data.lastServiceDate+'T00:00:00Z');date.setUTCDate(date.getUTCDate()+data.intervalDays!);return date.toISOString().slice(0,10);})():null);
    const calculatedDueOdometer=data.dueOdometer??(data.lastServiceOdometer!=null&&data.intervalKm!=null?data.lastServiceOdometer+data.intervalKm:null);
    const {data:row,error}=await context.supabase.from('vehicle_service_schedules').insert({
      business_id:data.businessId,branch_id:vehicle.branch_id,vehicle_id:data.vehicleId,
      service_name:data.serviceName,last_service_date:data.lastServiceDate||null,
      last_service_odometer:data.lastServiceOdometer??null,due_date:calculatedDueDate,
      due_odometer:calculatedDueOdometer,interval_days:data.intervalDays??null,
      interval_km:data.intervalKm??null,notes:data.notes||null,created_by:context.userId,
    }).select('id').single();
    if(error||!row)fail('Vehicle service reminder could not be saved. Check vehicle create permission and branch access.',error??undefined);
    return {id:row.id as string};
  });


const vehicleServiceScheduleChangeInput=z.object({
  businessId:id,scheduleId:id,operation:z.enum(['edit','cancel']),
  proposed:z.record(z.unknown()).nullable(),
  reason:z.string().trim().min(3).max(1000),idempotencyKey:z.string().min(8).max(160),
});
export const requestVehicleServiceScheduleChange=createServerFn({method:'POST'})
  .middleware([requireSupabaseAuth]).inputValidator(vehicleServiceScheduleChangeInput)
  .handler(async({data,context})=>{
    const {data:requestId,error}=await context.supabase.rpc('request_vehicle_service_schedule_change',{
      _business_id:data.businessId,_schedule_id:data.scheduleId,_operation:data.operation,
      _proposed:data.proposed,_reason:data.reason,_idempotency_key:data.idempotencyKey,
    });
    if(error||!requestId)fail('Service reminder approval request could not be submitted.',error??undefined);
    return {requestId:requestId as string};
  });

const executeVehicleServiceScheduleChangeInput=z.object({requestId:id,idempotencyKey:z.string().min(8).max(160)});
export const executeVehicleServiceScheduleChange=createServerFn({method:'POST'})
  .middleware([requireSupabaseAuth]).inputValidator(executeVehicleServiceScheduleChangeInput)
  .handler(async({data,context})=>{
    const {data:executionId,error}=await context.supabase.rpc('execute_vehicle_service_schedule_change',{
      _request_id:data.requestId,_idempotency_key:data.idempotencyKey,
    });
    if(error||!executionId)fail('Approved service reminder change could not be executed.',error??undefined);
    return {executionId:executionId as string};
  });
