import { useState, type FormEvent } from 'react';
import { useServerFn } from '@tanstack/react-start';
import { toast } from 'sonner';
import { Badge } from '@/components/ui/badge';
import { Button } from '@/components/ui/button';
import { Card, CardContent, CardHeader, CardTitle } from '@/components/ui/card';
import { Input } from '@/components/ui/input';
import { Label } from '@/components/ui/label';
import {
  decideVehicleRecordChange,
  executeVehicleRecordChange,
  requestVehicleRecordChange,
} from '@/lib/vehicle.functions';

type Vehicle = {
  id: string; registration_number: string; make_model: string;
  vehicle_type: string; energy_type: string; purchase_date: string | null; notes: string | null; status: string;
};
type Driver = {
  id: string; full_name: string; phone: string | null;
  licence_number: string | null; licence_expiry: string | null; notes?: string | null; status: string;
};
type ApprovalRequest = {
  request_id: string; source_record_id: string; action_code: string; operation: string;
  reason: string; source_snapshot: Record<string, unknown>; proposed_snapshot: Record<string, unknown> | null;
  requested_by: string; requested_at: string; decision: string; decision_reason: string | null;
  decided_by: string | null; decided_at: string | null; execution_id: string | null;
  execution_outcome: string | null; executed_at: string | null;
};
type Props = {
  businessId: string; userId: string; canEdit: boolean;
  vehicles: Vehicle[]; drivers: Driver[]; requests: ApprovalRequest[];
  onRefresh: () => void;
};

const vehicleFields = [
  ['registration_number', 'Registration number'],
  ['make_model', 'Make / model'],
  ['vehicle_type', 'Vehicle type'],
  ['energy_type', 'Fuel / energy'],
  ['purchase_date', 'Purchase date'],
  ['notes', 'Notes'],
] as const;
const driverFields = [
  ['full_name', 'Driver name'],
  ['phone', 'Phone'],
  ['licence_number', 'Licence number'],
  ['licence_expiry', 'Licence expiry'],
  ['notes', 'Notes'],
] as const;

export function VehicleChangeApprovalPanel({businessId,userId,canEdit,vehicles,drivers,requests,onRefresh}:Props) {
  const requestChange=useServerFn(requestVehicleRecordChange);
  const decideChange=useServerFn(decideVehicleRecordChange);
  const executeChange=useServerFn(executeVehicleRecordChange);
  const [recordKind,setRecordKind]=useState<'vehicle'|'driver'|''>('');
  const [recordId,setRecordId]=useState('');
  const [operation,setOperation]=useState<'edit'|'delete'>('edit');
  const [values,setValues]=useState<Record<string,string>>({});
  const [reason,setReason]=useState('');
  const [decisionReason,setDecisionReason]=useState('');
  const [busy,setBusy]=useState('');

  function begin(kind:'vehicle'|'driver',id:string,op:'edit'|'delete') {
    const row=kind==='vehicle'?vehicles.find(v=>v.id===id):drivers.find(v=>v.id===id);
    if(!row)return;
    setRecordKind(kind);setRecordId(id);setOperation(op);setReason('');
    setValues(op==='delete'?{}:kind==='vehicle'?{
      registration_number:(row as Vehicle).registration_number,
      make_model:(row as Vehicle).make_model,
      vehicle_type:(row as Vehicle).vehicle_type,
      energy_type:(row as Vehicle).energy_type,
      purchase_date:(row as Vehicle).purchase_date??'',
      notes:(row as Vehicle).notes??'',
    }:{
      full_name:(row as Driver).full_name,
      phone:(row as Driver).phone??'',
      licence_number:(row as Driver).licence_number??'',
      licence_expiry:(row as Driver).licence_expiry??'',
      notes:(row as Driver).notes??'',
    });
  }

  async function submitRequest(e:FormEvent) {
    e.preventDefault();
    if(!recordKind||!recordId)return;
    setBusy('request');
    try {
      const proposed=operation==='delete'?null:Object.fromEntries(
        Object.entries(values).map(([key,value])=>[key,['purchase_date','licence_expiry','phone','licence_number','notes'].includes(key)?(value||null):value])
      );
      await requestChange({data:{
        businessId,recordKind,recordId,operation,proposed,reason,
        idempotencyKey:crypto.randomUUID(),
      }});
      toast.success('Approval request submitted');
      setRecordKind('');setRecordId('');setReason('');setValues({});
      onRefresh();
    } catch(error) {
      toast.error(error instanceof Error?error.message:'Could not submit approval request.');
    } finally {setBusy('');}
  }

  async function review(request:ApprovalRequest,decision:'approved'|'rejected') {
    if(!decisionReason.trim()) {toast.error('Enter a decision reason first.');return;}
    setBusy(request.request_id);
    try {
      await decideChange({data:{requestId:request.request_id,decision,reason:decisionReason}});
      if(decision==='approved') {
        await executeChange({data:{requestId:request.request_id,idempotencyKey:'vehicle-exec-'+request.request_id}});
        toast.success('Approved change processed');
      } else toast.success('Change request rejected');
      setDecisionReason('');
      onRefresh();
    } catch(error) {
      toast.error(error instanceof Error?error.message:'Could not complete the approval action.');
      onRefresh();
    } finally {setBusy('');}
  }

  async function retryExecution(request:ApprovalRequest) {
    setBusy(request.request_id);
    try {
      await executeChange({data:{requestId:request.request_id,idempotencyKey:'vehicle-exec-'+request.request_id}});
      toast.success('Approved change execution checked');
      onRefresh();
    } catch(error) {
      toast.error(error instanceof Error?error.message:'Could not execute approved change.');
    } finally {setBusy('');}
  }

  const sourceLabel=(r:ApprovalRequest)=>{
    const v=vehicles.find(x=>x.id===r.source_record_id),d=drivers.find(x=>x.id===r.source_record_id);
    return v? v.registration_number+' · '+v.make_model : d?d.full_name:r.source_record_id;
  };
  const fields=recordKind==='vehicle'?vehicleFields:driverFields;

  return <Card>
    <CardHeader><CardTitle className="text-base">Vehicle & driver change approvals</CardTitle></CardHeader>
    <CardContent className="space-y-4">
      {canEdit&&<div className="flex flex-wrap gap-2">
        {vehicles.filter(v=>v.status!=='inactive').map(v=><div key={v.id} className="flex items-center gap-1 rounded-md border p-2 text-xs">
          <span>{v.registration_number}</span>
          <Button size="sm" variant="outline" onClick={()=>begin('vehicle',v.id,'edit')}>Request edit</Button>
          <Button size="sm" variant="ghost" onClick={()=>begin('vehicle',v.id,'delete')}>Deactivate</Button>
        </div>)}
        {drivers.filter(d=>d.status!=='inactive').map(d=><div key={d.id} className="flex items-center gap-1 rounded-md border p-2 text-xs">
          <span>{d.full_name}</span>
          <Button size="sm" variant="outline" onClick={()=>begin('driver',d.id,'edit')}>Request edit</Button>
          <Button size="sm" variant="ghost" onClick={()=>begin('driver',d.id,'delete')}>Deactivate</Button>
        </div>)}
      </div>}

      {recordKind&&<form onSubmit={submitRequest} className="space-y-3 rounded-lg border p-3">
        <div className="flex items-center justify-between gap-2">
          <p className="font-medium">{operation==='delete'?'Request deactivation':'Request edit'} · {recordKind}</p>
          <Button type="button" size="sm" variant="ghost" onClick={()=>setRecordKind('')}>Close</Button>
        </div>
        {operation==='edit'&&<div className="grid gap-3 sm:grid-cols-2">
          {fields.map(([key,label])=><div className="grid gap-1" key={key}>
            <Label>{label}</Label>
            {key==='vehicle_type'?<select className="h-10 rounded-md border bg-background px-3 text-sm" value={values[key]??''} onChange={e=>setValues(v=>({...v,[key]:e.target.value}))}>{['car','motorcycle','scooter','van','pickup','truck','other'].map(x=><option key={x}>{x}</option>)}</select>
            :key==='energy_type'?<select className="h-10 rounded-md border bg-background px-3 text-sm" value={values[key]??''} onChange={e=>setValues(v=>({...v,[key]:e.target.value}))}>{['petrol','diesel','electric','hybrid','cng','other'].map(x=><option key={x}>{x}</option>)}</select>
            :<Input type={key==='purchase_date'||key==='licence_expiry'?'date':'text'} value={values[key]??''} onChange={e=>setValues(v=>({...v,[key]:e.target.value}))}/>}
          </div>)}
        </div>}
        <div className="grid gap-1">
          <Label>Reason for change (required)</Label>
          <textarea className="min-h-20 rounded-md border bg-background p-2 text-sm" value={reason} onChange={e=>setReason(e.target.value)} minLength={3} maxLength={1000} required/>
        </div>
        <Button type="submit" disabled={busy==='request'||reason.trim().length<3}>{busy==='request'?'Submitting…':'Submit for approval'}</Button>
      </form>}

      <div className="space-y-2">
        <p className="text-sm font-medium">Approval queue</p>
        {requests.length===0?<p className="text-sm text-muted-foreground">No vehicle or driver change requests.</p>:requests.map(r=><div key={r.request_id} className="space-y-2 rounded-lg border p-3">
          <div className="flex flex-wrap items-center justify-between gap-2">
            <div><p className="font-medium text-sm">{sourceLabel(r)} · {r.action_code.replaceAll('_',' ')}</p><p className="text-xs text-muted-foreground">{r.reason} · {new Date(r.requested_at).toLocaleString()}</p></div>
            <Badge variant={r.execution_outcome==='executed'?'default':r.decision==='rejected'?'destructive':'secondary'}>{r.execution_outcome??r.decision}</Badge>
          </div>
          {r.proposed_snapshot&&<pre className="overflow-x-auto rounded bg-muted p-2 text-xs">{JSON.stringify(r.proposed_snapshot,null,2)}</pre>}
          {r.decision==='pending'&&canEdit&&r.requested_by!==userId&&<div className="space-y-2">
            <Input placeholder="Decision reason (required)" value={decisionReason} onChange={e=>setDecisionReason(e.target.value)}/>
            <div className="flex gap-2"><Button size="sm" disabled={busy===r.request_id||decisionReason.trim().length<3} onClick={()=>void review(r,'approved')}>Approve & apply</Button><Button size="sm" variant="outline" disabled={busy===r.request_id||decisionReason.trim().length<3} onClick={()=>void review(r,'rejected')}>Reject</Button></div>
          </div>}
          {r.decision==='approved'&&!r.execution_outcome&&r.decided_by===userId&&<Button size="sm" variant="outline" disabled={busy===r.request_id} onClick={()=>void retryExecution(r)}>Retry approved execution</Button>}
        </div>)}
      </div>
    </CardContent>
  </Card>;
}
