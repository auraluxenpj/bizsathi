import { useMemo, useState, type FormEvent } from 'react';
import { useServerFn } from '@tanstack/react-start';
import { toast } from 'sonner';
import { Badge } from '@/components/ui/badge';
import { Button } from '@/components/ui/button';
import { Card, CardContent, CardHeader, CardTitle } from '@/components/ui/card';
import { Input } from '@/components/ui/input';
import { Label } from '@/components/ui/label';
import {
  decideVehicleRecordChange,
  executeVehicleFinancialRecordChange,
  requestVehicleFinancialRecordChange,
} from '@/lib/vehicle.functions';

type Activity = {
  id:string;vehicle_id:string;activity_type:string;activity_date:string;amount:number;description:string|null;
  record_status:'active'|'voided';
};
type Loan = {
  id:string;vehicle_id:string;lender:string;loan_reference:string|null;principal:number;annual_interest_rate:number;
  start_date:string;emi_amount:number;next_due_date:string|null;status:string;notes:string|null;
};
type Payment = {
  id:string;loan_id:string;payment_date:string;amount:number;principal_component:number|null;
  interest_component:number|null;reference:string|null;notes:string|null;record_status:'active'|'voided';
};
type Request = {
  request_id:string;source_record_id:string;action_code:string;operation:string;reason:string;
  source_snapshot:Record<string,unknown>;proposed_snapshot:Record<string,unknown>|null;
  requested_by:string;requested_at:string;decision:string;decision_reason:string|null;
  decided_by:string|null;decided_at:string|null;execution_id:string|null;execution_outcome:string|null;executed_at:string|null;
};
type Props = {
  businessId:string;userId:string;canEdit:boolean;
  activities:Activity[];loans:Loan[];payments:Payment[];
  vehicles:Array<{id:string;registration_number:string}>;
  accountingLinks:Array<{activity_id:string;voucher_id:string}>;
  loanAccountingLinks:Array<{source_kind:string;source_id:string;voucher_id:string}>;
  requests:Request[];onRefresh:()=>void;
};

const fields:Record<string,Array<{key:string;label:string;type?:string;optional?:boolean}>>={
  activity:[
    {key:'activity_type',label:'Activity type'},
    {key:'activity_date',label:'Date',type:'date'},
    {key:'amount',label:'Amount (NPR)',type:'number'},
    {key:'description',label:'Description',optional:true},
  ],
  loan:[
    {key:'lender',label:'Lender'},
    {key:'loan_reference',label:'Loan reference',optional:true},
    {key:'principal',label:'Principal (NPR)',type:'number'},
    {key:'annual_interest_rate',label:'Annual interest (%)',type:'number'},
    {key:'start_date',label:'Start date',type:'date'},
    {key:'emi_amount',label:'Scheduled EMI (NPR)',type:'number'},
    {key:'next_due_date',label:'Next due date',type:'date',optional:true},
    {key:'notes',label:'Notes',optional:true},
  ],
  emi:[
    {key:'payment_date',label:'Payment date',type:'date'},
    {key:'amount',label:'EMI amount (NPR)',type:'number'},
    {key:'principal_component',label:'Principal component',type:'number'},
    {key:'interest_component',label:'Interest component',type:'number'},
    {key:'reference',label:'Payment reference',optional:true},
    {key:'notes',label:'Notes',optional:true},
  ],
};

export function VehicleFinancialApprovalPanel(props:Props) {
  const requestChange=useServerFn(requestVehicleFinancialRecordChange);
  const decideChange=useServerFn(decideVehicleRecordChange);
  const executeChange=useServerFn(executeVehicleFinancialRecordChange);
  const [kind,setKind]=useState<'activity'|'loan'|'emi'>('activity');
  const [recordId,setRecordId]=useState('');
  const [operation,setOperation]=useState<'edit'|'delete'>('edit');
  const [values,setValues]=useState<Record<string,string>>({});
  const [reason,setReason]=useState('');
  const [decisionReason,setDecisionReason]=useState('');
  const [busy,setBusy]=useState('');

  const postedActivity=useMemo(()=>new Set(props.accountingLinks.map(x=>x.activity_id)),[props.accountingLinks]);
  const postedLoans=useMemo(()=>new Set(props.loanAccountingLinks.filter(x=>x.source_kind==='disbursement').map(x=>x.source_id)),[props.loanAccountingLinks]);
  const postedEmis=useMemo(()=>new Set(props.loanAccountingLinks.filter(x=>x.source_kind==='emi').map(x=>x.source_id)),[props.loanAccountingLinks]);
  const activePaymentsByLoan=useMemo(()=>new Set(props.payments.filter(x=>x.record_status!=='voided').map(x=>x.loan_id)),[props.payments]);

  const choices=useMemo(()=>{
    if(kind==='activity')return props.activities.filter(x=>x.record_status!=='voided'&&!postedActivity.has(x.id)).map(x=>({
      id:x.id,label:`${props.vehicles.find(v=>v.id===x.vehicle_id)?.registration_number??'Vehicle'} · ${x.activity_type} · ${x.activity_date} · NPR ${Number(x.amount).toLocaleString()}`,
      row:x as unknown as Record<string,unknown>,
    }));
    if(kind==='loan')return props.loans.filter(x=>x.status!=='voided'&&!postedLoans.has(x.id)&&!activePaymentsByLoan.has(x.id)).map(x=>({
      id:x.id,label:`${props.vehicles.find(v=>v.id===x.vehicle_id)?.registration_number??'Vehicle'} · ${x.lender} · NPR ${Number(x.principal).toLocaleString()}`,
      row:x as unknown as Record<string,unknown>,
    }));
    return props.payments.filter(x=>x.record_status!=='voided'&&!postedEmis.has(x.id)).map(x=>({
      id:x.id,label:`${props.loans.find(l=>l.id===x.loan_id)?.lender??'Vehicle loan'} · ${x.payment_date} · NPR ${Number(x.amount).toLocaleString()}`,
      row:x as unknown as Record<string,unknown>,
    }));
  },[kind,props.activities,props.loans,props.payments,props.vehicles,postedActivity,postedLoans,postedEmis,activePaymentsByLoan]);

  function chooseRecord(id:string) {
    setRecordId(id);
    const row=choices.find(x=>x.id===id)?.row;
    if(!row){setValues({});return;}
    setValues(Object.fromEntries(fields[kind].map(f=>[f.key,row[f.key]==null?'':String(row[f.key])])));
    setReason('');
  }
  function changeKind(next:'activity'|'loan'|'emi') {
    setKind(next);setRecordId('');setValues({});setReason('');
  }
  async function submit(e:FormEvent) {
    e.preventDefault();
    if(!recordId)return;
    setBusy('request');
    try {
      const proposed=operation==='delete'?null:Object.fromEntries(fields[kind].map(f=>{
        const value=values[f.key]??'';
        return [f.key,f.type==='number'?(value===''?null:Number(value)):(f.optional&&value===''?null:value)];
      }));
      await requestChange({data:{
        businessId:props.businessId,recordKind:kind,recordId,operation,
        proposed:proposed as Record<string,unknown>|null,reason,idempotencyKey:crypto.randomUUID(),
      }});
      toast.success('Vehicle financial change sent for approval');
      setRecordId('');setValues({});setReason('');props.onRefresh();
    } catch(error) {
      toast.error(error instanceof Error?error.message:'Could not submit the financial change request.');
    } finally {setBusy('');}
  }
  async function review(request:Request,decision:'approved'|'rejected') {
    if(reason.trim().length<3 && decisionReason.trim().length<3){toast.error('Enter a decision reason.');return;}
    setBusy(request.request_id);
    try {
      await decideChange({data:{requestId:request.request_id,decision,reason:decisionReason}});
      if(decision==='approved') {
        await executeChange({data:{requestId:request.request_id,idempotencyKey:'vehicle-financial-exec-'+request.request_id}});
        toast.success('Approved vehicle financial change applied');
      } else toast.success('Vehicle financial change rejected');
      setDecisionReason('');props.onRefresh();
    } catch(error) {
      toast.error(error instanceof Error?error.message:'Could not complete the approval action.');
      props.onRefresh();
    } finally {setBusy('');}
  }
  async function retry(request:Request) {
    setBusy(request.request_id);
    try {
      await executeChange({data:{requestId:request.request_id,idempotencyKey:'vehicle-financial-exec-'+request.request_id}});
      toast.success('Approved change execution completed');props.onRefresh();
    } catch(error) {
      toast.error(error instanceof Error?error.message:'Approved change could not be executed.');
    } finally {setBusy('');}
  }

  const sourceLabel=(r:Request)=>{
    const activity=props.activities.find(x=>x.id===r.source_record_id);
    const loan=props.loans.find(x=>x.id===r.source_record_id);
    const payment=props.payments.find(x=>x.id===r.source_record_id);
    return activity?`${props.vehicles.find(v=>v.id===activity.vehicle_id)?.registration_number??'Vehicle'} · ${activity.activity_type}`
      :loan?`${props.vehicles.find(v=>v.id===loan.vehicle_id)?.registration_number??'Vehicle'} · ${loan.lender}`
      :payment?`${props.loans.find(l=>l.id===payment.loan_id)?.lender??'Loan'} · EMI ${payment.payment_date}`
      :r.source_record_id;
  };

  return <Card>
    <CardHeader><CardTitle className="text-base">Vehicle activity, loan & EMI approvals</CardTitle></CardHeader>
    <CardContent className="space-y-4">
      {props.canEdit&&<form onSubmit={submit} className="space-y-3 rounded-lg border p-3">
        <div className="grid gap-3 sm:grid-cols-3">
          <div className="grid gap-1"><Label>Record type</Label><select className="h-10 rounded-md border bg-background px-3 text-sm" value={kind} onChange={e=>changeKind(e.target.value as typeof kind)}><option value="activity">Vehicle activity</option><option value="loan">Vehicle loan</option><option value="emi">EMI payment</option></select></div>
          <div className="grid gap-1 sm:col-span-2"><Label>Record</Label><select className="h-10 rounded-md border bg-background px-3 text-sm" value={recordId} onChange={e=>chooseRecord(e.target.value)}><option value="">Select unposted record</option>{choices.map(x=><option key={x.id} value={x.id}>{x.label}</option>)}</select></div>
        </div>
        <div className="flex flex-wrap gap-2"><Button type="button" size="sm" variant={operation==='edit'?'default':'outline'} onClick={()=>setOperation('edit')}>Request edit</Button><Button type="button" size="sm" variant={operation==='delete'?'destructive':'outline'} onClick={()=>setOperation('delete')}>Request void</Button></div>
        {operation==='edit'&&recordId&&<div className="grid gap-3 sm:grid-cols-2">{fields[kind].map(f=><div className="grid gap-1" key={f.key}><Label>{f.label}</Label><Input type={f.type??'text'} value={values[f.key]??''} onChange={e=>setValues(v=>({...v,[f.key]:e.target.value}))}/></div>)}</div>}
        <div className="grid gap-1"><Label>Reason for change (required)</Label><textarea className="min-h-20 rounded-md border bg-background p-2 text-sm" minLength={3} maxLength={1000} value={reason} onChange={e=>setReason(e.target.value)} required/></div>
        <Button type="submit" disabled={!recordId||busy==='request'||reason.trim().length<3}>{busy==='request'?'Submitting…':'Submit for approval'}</Button>
        {choices.length===0&&<p className="text-xs text-muted-foreground">No eligible unposted records of this type. Voucher-linked records are locked pending the reversal/replacement workflow.</p>}
      </form>}
      <div className="space-y-2">
        <p className="text-sm font-medium">Financial change approval queue</p>
        {props.requests.length===0?<p className="text-sm text-muted-foreground">No financial change requests.</p>:props.requests.map(r=><div key={r.request_id} className="space-y-2 rounded-lg border p-3">
          <div className="flex flex-wrap items-center justify-between gap-2"><div><p className="text-sm font-medium">{sourceLabel(r)} · {r.action_code.replaceAll('_',' ')}</p><p className="text-xs text-muted-foreground">{r.reason} · {new Date(r.requested_at).toLocaleString()}</p></div><Badge variant={r.execution_outcome==='executed'?'default':r.decision==='rejected'?'destructive':'secondary'}>{r.execution_outcome??r.decision}</Badge></div>
          {r.proposed_snapshot&&<pre className="overflow-x-auto rounded bg-muted p-2 text-xs">{JSON.stringify(r.proposed_snapshot,null,2)}</pre>}
          {r.decision==='pending'&&props.canEdit&&r.requested_by!==props.userId&&<div className="space-y-2"><Input placeholder="Decision reason (required)" value={decisionReason} onChange={e=>setDecisionReason(e.target.value)}/><div className="flex gap-2"><Button size="sm" disabled={busy===r.request_id||decisionReason.trim().length<3} onClick={()=>void review(r,'approved')}>Approve & apply</Button><Button size="sm" variant="outline" disabled={busy===r.request_id||decisionReason.trim().length<3} onClick={()=>void review(r,'rejected')}>Reject</Button></div></div>}
          {r.decision==='approved'&&!r.execution_outcome&&r.decided_by===props.userId&&<Button size="sm" variant="outline" disabled={busy===r.request_id} onClick={()=>void retry(r)}>Retry approved execution</Button>}
        </div>)}
      </div>
    </CardContent>
  </Card>;
}
