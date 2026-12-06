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
  executeVehicleServiceScheduleChange,
  requestVehicleServiceScheduleChange,
} from '@/lib/vehicle.functions';

type Schedule = {
  id:string; vehicle_id:string; service_name:string; last_service_date:string|null;
  last_service_odometer:number|null; due_date:string|null; due_odometer:number|null;
  interval_days:number|null; interval_km:number|null; notes:string|null; status:string;
};
type Request = {
  request_id:string; source_record_id:string; action_code:string; operation:string;
  reason:string; source_snapshot:Record<string,unknown>; proposed_snapshot:Record<string,unknown>|null;
  requested_by:string; requested_at:string; decision:string; decision_reason:string|null;
  decided_by:string|null; decided_at:string|null; execution_id:string|null;
  execution_outcome:string|null; executed_at:string|null;
};
type Props = {
  businessId:string; userId:string; canEdit:boolean; schedules:Schedule[];
  vehicles:Array<{id:string;registration_number:string}>; requests:Request[]; onRefresh:()=>void;
};

export function VehicleServiceScheduleApprovalPanel({businessId,userId,canEdit,schedules,vehicles,requests,onRefresh}:Props) {
  const submit=useServerFn(requestVehicleServiceScheduleChange);
  const decide=useServerFn(decideVehicleRecordChange);
  const execute=useServerFn(executeVehicleServiceScheduleChange);
  const [scheduleId,setScheduleId]=useState('');
  const [operation,setOperation]=useState<'edit'|'cancel'>('edit');
  const [reason,setReason]=useState('');
  const [decisionReason,setDecisionReason]=useState('');
  const [busy,setBusy]=useState('');
  const [values,setValues]=useState<Record<string,string>>({});
  const selected=schedules.find(x=>x.id===scheduleId);
  function begin(id:string,op:'edit'|'cancel') {
    const row=schedules.find(x=>x.id===id); if(!row)return;
    setScheduleId(id);setOperation(op);setReason('');
    setValues({
      service_name:row.service_name,last_service_date:row.last_service_date??'',
      last_service_odometer:row.last_service_odometer==null?'':String(row.last_service_odometer),
      due_date:row.due_date??'',due_odometer:row.due_odometer==null?'':String(row.due_odometer),
      interval_days:row.interval_days==null?'':String(row.interval_days),
      interval_km:row.interval_km==null?'':String(row.interval_km),notes:row.notes??'',
    });
  }
  async function submitRequest(e:FormEvent) {
    e.preventDefault(); if(!selected)return;
    const proposed=operation==='cancel'?null:{
      service_name:values.service_name.trim(),
      last_service_date:values.last_service_date||null,
      last_service_odometer:values.last_service_odometer===''?null:Number(values.last_service_odometer),
      due_date:values.due_date||null,
      due_odometer:values.due_odometer===''?null:Number(values.due_odometer),
      interval_days:values.interval_days===''?null:Number(values.interval_days),
      interval_km:values.interval_km===''?null:Number(values.interval_km),
      notes:values.notes||null,
    };
    setBusy('request');
    try {
      await submit({data:{businessId,scheduleId:selected.id,operation,proposed,reason,idempotencyKey:crypto.randomUUID()}});
      toast.success('Service reminder change submitted for approval');
      setScheduleId('');setReason('');onRefresh();
    } catch(error) { toast.error(error instanceof Error?error.message:'Could not submit service reminder change.'); }
    finally {setBusy('');}
  }
  async function review(r:Request,decision:'approved'|'rejected') {
    if(decisionReason.trim().length<3){toast.error('Enter a decision reason first.');return;}
    setBusy(r.request_id);
    try {
      await decide({data:{requestId:r.request_id,decision,reason:decisionReason}});
      if(decision==='approved') {
        await execute({data:{requestId:r.request_id,idempotencyKey:'vehicle-service-exec-'+r.request_id}});
        toast.success('Approved service reminder change processed');
      } else toast.success('Service reminder change rejected');
      setDecisionReason('');onRefresh();
    } catch(error) {toast.error(error instanceof Error?error.message:'Could not complete approval action.');onRefresh();}
    finally {setBusy('');}
  }
  async function retry(r:Request) {
    setBusy(r.request_id);
    try {await execute({data:{requestId:r.request_id,idempotencyKey:'vehicle-service-exec-'+r.request_id}});toast.success('Approved change execution checked');onRefresh();}
    catch(error){toast.error(error instanceof Error?error.message:'Could not execute approved change.');}
    finally{setBusy('');}
  }
  const label=(r:Request)=>{
    const row=schedules.find(x=>x.id===r.source_record_id);
    const vehicle=row?vehicles.find(v=>v.id===row.vehicle_id):undefined;
    return (vehicle?.registration_number??'Vehicle')+' · '+String(r.source_snapshot.service_name??'Service reminder');
  };
  const fields:Array<[string,string,string]>=[
    ['service_name','Service name','text'],['last_service_date','Last service date','date'],
    ['last_service_odometer','Last service odometer (km)','number'],['due_date','Next due date','date'],
    ['due_odometer','Next due odometer (km)','number'],['interval_days','Repeat interval (days)','number'],
    ['interval_km','Repeat interval (km)','number'],['notes','Notes','text'],
  ];
  return <Card>
    <CardHeader><CardTitle className="text-base">Service reminder change approvals</CardTitle></CardHeader>
    <CardContent className="space-y-4">
      {canEdit&&<div className="flex flex-wrap gap-2">
        {schedules.filter(s=>s.status==='active').map(s=>{
          const vehicle=vehicles.find(v=>v.id===s.vehicle_id);
          return <div key={s.id} className="flex items-center gap-2 rounded-md border p-2 text-xs">
            <span>{vehicle?.registration_number??'Vehicle'} · {s.service_name}</span>
            <Button size="sm" variant="outline" onClick={()=>begin(s.id,'edit')}>Request edit</Button>
            <Button size="sm" variant="ghost" onClick={()=>begin(s.id,'cancel')}>Cancel reminder</Button>
          </div>;
        })}
      </div>}
      {selected&&<form onSubmit={submitRequest} className="space-y-3 rounded-lg border p-3">
        <div className="flex items-center justify-between gap-2">
          <p className="font-medium">{operation==='cancel'?'Request reminder cancellation':'Request reminder edit'}</p>
          <Button type="button" size="sm" variant="ghost" onClick={()=>setScheduleId('')}>Close</Button>
        </div>
        {operation==='edit'&&<div className="grid gap-3 sm:grid-cols-2">
          {fields.map(([key,label,type])=><div className="grid gap-1" key={key}>
            <Label>{label}</Label>
            <Input type={type} value={values[key]??''} min={type==='number'?'0':undefined}
              onChange={e=>setValues(v=>({...v,[key]:e.target.value}))}/>
          </div>)}
        </div>}
        <div className="grid gap-1"><Label>Reason for change (required)</Label>
          <textarea className="min-h-20 rounded-md border bg-background p-2 text-sm" value={reason}
            onChange={e=>setReason(e.target.value)} minLength={3} maxLength={1000} required/>
        </div>
        <Button type="submit" disabled={busy==='request'||reason.trim().length<3}>
          {busy==='request'?'Submitting…':'Submit for approval'}
        </Button>
      </form>}
      <div className="space-y-2">
        <p className="text-sm font-medium">Approval queue</p>
        {requests.length===0?<p className="text-sm text-muted-foreground">No service reminder change requests.</p>:requests.map(r=><div key={r.request_id} className="space-y-2 rounded-lg border p-3">
          <div className="flex flex-wrap items-center justify-between gap-2">
            <div><p className="text-sm font-medium">{label(r)} · {r.operation}</p>
              <p className="text-xs text-muted-foreground">{r.reason} · {new Date(r.requested_at).toLocaleString()}</p></div>
            <Badge variant={r.execution_outcome==='executed'?'default':r.decision==='rejected'?'destructive':'secondary'}>{r.execution_outcome??r.decision}</Badge>
          </div>
          {r.proposed_snapshot&&<pre className="overflow-x-auto rounded bg-muted p-2 text-xs">{JSON.stringify(r.proposed_snapshot,null,2)}</pre>}
          {r.decision==='pending'&&canEdit&&r.requested_by!==userId&&<div className="space-y-2">
            <Input placeholder="Decision reason (required)" value={decisionReason} onChange={e=>setDecisionReason(e.target.value)}/>
            <div className="flex gap-2">
              <Button size="sm" disabled={!!busy} onClick={()=>void review(r,'approved')}>Approve & apply</Button>
              <Button size="sm" variant="destructive" disabled={!!busy} onClick={()=>void review(r,'rejected')}>Reject</Button>
            </div>
          </div>}
          {r.decision==='approved'&&r.execution_outcome!=='executed'&&canEdit&&r.decided_by===userId&&
            <Button size="sm" variant="outline" disabled={!!busy} onClick={()=>void retry(r)}>Retry execution</Button>}
          {r.decision_reason&&<p className="text-xs text-muted-foreground">Decision: {r.decision_reason}</p>}
        </div>)}
      </div>
    </CardContent>
  </Card>;
}
