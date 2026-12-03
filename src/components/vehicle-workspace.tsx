/* eslint-disable @typescript-eslint/no-explicit-any */
import { useState } from 'react';
import { useQuery, useQueryClient, useSuspenseQuery } from '@tanstack/react-query';
import { useServerFn } from '@tanstack/react-start';
import { toast } from 'sonner';
import { businessQuery } from '@/lib/inventory-queries';
import { getVehicleWorkspace, saveVehicle, saveVehicleDriver, saveVehicleActivity, saveVehicleLoan, recordVehicleLoanPayment, postVehicleActivityVoucher } from '@/lib/vehicle.functions';
import { formatNPR } from '@/lib/format';
import { Button } from '@/components/ui/button';
import { Card, CardContent, CardHeader, CardTitle } from '@/components/ui/card';
import { Input } from '@/components/ui/input';
import { Label } from '@/components/ui/label';
import { Tabs, TabsContent, TabsList, TabsTrigger } from '@/components/ui/tabs';
import { Badge } from '@/components/ui/badge';
import { useCan } from '@/lib/permission-checklist';
import type { ReactNode } from 'react';
import { CarFront, Fuel, Plus, Users, Wallet } from 'lucide-react';

const today=()=>new Date().toLocaleDateString('en-CA');
function Field({label,children}:{label:string;children:ReactNode}){return <div className="grid gap-1.5"><Label>{label}</Label>{children}</div>}
function Section({title,children}:{title:string;children:ReactNode}){return <Card><CardHeader><CardTitle className="text-base">{title}</CardTitle></CardHeader><CardContent>{children}</CardContent></Card>}
export function VehicleWorkspace(){
 const {data:businesses}=useSuspenseQuery(businessQuery);
 const [selectedBusinessId,setSelectedBusinessId]=useState('');
 const businessId=businesses.find(b=>b.id===selectedBusinessId)?.id??businesses[0]?.id??'';
 const client=useQueryClient();
 const canCreate=useCan(businessId)('expenses.create');
 const load=useServerFn(getVehicleWorkspace), addVehicle=useServerFn(saveVehicle), addDriver=useServerFn(saveVehicleDriver), addActivity=useServerFn(saveVehicleActivity), addLoan=useServerFn(saveVehicleLoan), addPayment=useServerFn(recordVehicleLoanPayment), postActivity=useServerFn(postVehicleActivityVoucher);
 const q=useQuery({queryKey:['vehicle-workspace',businessId],queryFn:()=>load({data:{businessId}}),enabled:!!businessId,retry:false});
 const [tab,setTab]=useState('summary');
 const [registration,setRegistration]=useState(''),[model,setModel]=useState(''),[branch,setBranch]=useState(''),[type,setType]=useState('car'),[energy,setEnergy]=useState('petrol'),[opening,setOpening]=useState('0'),[current,setCurrent]=useState('0');
 const [driverName,setDriverName]=useState(''),[driverPhone,setDriverPhone]=useState(''),[licence,setLicence]=useState('');
 const [vehicle,setVehicle]=useState(''),[activityType,setActivityType]=useState('fuel'),[activityDate,setActivityDate]=useState(today()),[activityAmount,setActivityAmount]=useState(''),[activityOdo,setActivityOdo]=useState(''),[activityDriver,setActivityDriver]=useState('');
 const [loanVehicle,setLoanVehicle]=useState(''),[lender,setLender]=useState(''),[principal,setPrincipal]=useState(''),[rate,setRate]=useState('0'),[emi,setEmi]=useState(''),[loanDate,setLoanDate]=useState(today()),[dueDate,setDueDate]=useState('');
 const [paymentLoan,setPaymentLoan]=useState(''),[paymentAmount,setPaymentAmount]=useState(''),[paymentDate,setPaymentDate]=useState(today()),[paymentPrincipal,setPaymentPrincipal]=useState(''),[paymentInterest,setPaymentInterest]=useState('');
 const [postingAccount,setPostingAccount]=useState('');
 const refresh=()=>client.invalidateQueries({queryKey:['vehicle-workspace',businessId]});
 async function run<T>(fn:()=>Promise<T>,success:string){try{await fn();toast.success(success);refresh();}catch(e){toast.error(e instanceof Error?e.message:'Could not save record.');}}
 if(!businessId)return <main className="mx-auto max-w-5xl p-6"><h1 className="text-2xl font-semibold">Vehicle Management</h1><p className="mt-3 text-sm text-muted-foreground">Business workspace access required.</p></main>;
 if(q.isPending)return <main className="mx-auto max-w-5xl p-6">Loading Vehicle Management…</main>;
 if(q.isError)return <main className="mx-auto max-w-5xl p-6"><h1 className="text-2xl font-semibold">Vehicle Management</h1><p className="mt-3 text-sm text-destructive">{q.error.message}</p></main>;
 const d=q.data!, vehicles=d.vehicles, logs=d.logs, loans=d.loans;
 const expenseTypes=['fuel','charging','service','repair','other'];
 const totalOperating=logs.filter(x=>expenseTypes.includes(x.activity_type)).reduce((s,x)=>s+Number(x.amount||0),0);
 const postedActivityIds=new Set(d.accountingLinks.map(x=>x.activity_id));
 const selectedPostingAccount=d.paymentAccounts.find(x=>x.id===postingAccount)?.id??d.paymentAccounts.find(x=>x.isActive)?.id??'';
 const monthKey=today().slice(0,7), yearKey=today().slice(0,4);
 const monthLogs=logs.filter(x=>x.activity_date.startsWith(monthKey));
 const yearLogs=logs.filter(x=>x.activity_date.startsWith(yearKey));
 const sumType=(rows:typeof logs,type:string)=>rows.filter(x=>x.activity_type===type).reduce((s,x)=>s+Number(x.amount||0),0);
 const monthIncome=sumType(monthLogs,'income'), monthCosts=monthLogs.filter(x=>expenseTypes.includes(x.activity_type)).reduce((s,x)=>s+Number(x.amount||0),0);
 const yearIncome=sumType(yearLogs,'income'), yearCosts=yearLogs.filter(x=>expenseTypes.includes(x.activity_type)).reduce((s,x)=>s+Number(x.amount||0),0);
 return <main className="mx-auto max-w-6xl px-4 py-6 md:px-8">
  <header className="mb-5 flex flex-wrap items-end justify-between gap-3"><div><h1 className="text-2xl font-bold">Vehicle Management</h1><p className="mt-1 text-sm text-muted-foreground">Track vehicles, drivers, running costs, EV charging and finance in one workspace.</p></div>{businesses.length>1&&<div className="grid min-w-56 gap-1.5"><Label>Business</Label><select className="h-10 rounded-md border bg-background px-3 text-sm" value={businessId} onChange={e=>setSelectedBusinessId(e.target.value)}>{businesses.map(b=><option key={b.id} value={b.id}>{b.name}</option>)}</select></div>}</header>
  <div className="mb-5 grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
   <Card><CardContent className="flex items-center gap-3 p-4"><CarFront className="size-5 text-muted-foreground"/><div><p className="text-xs text-muted-foreground">Vehicles</p><p className="text-xl font-semibold">{vehicles.length}</p></div></CardContent></Card>
   <Card><CardContent className="flex items-center gap-3 p-4"><Users className="size-5 text-muted-foreground"/><div><p className="text-xs text-muted-foreground">Drivers</p><p className="text-xl font-semibold">{d.drivers.length}</p></div></CardContent></Card>
   <Card><CardContent className="flex items-center gap-3 p-4"><Fuel className="size-5 text-muted-foreground"/><div><p className="text-xs text-muted-foreground">Vehicle operating costs</p><p className="text-xl font-semibold">{formatNPR(totalOperating)}</p></div></CardContent></Card>
   <Card><CardContent className="flex items-center gap-3 p-4"><Wallet className="size-5 text-muted-foreground"/><div><p className="text-xs text-muted-foreground">Active loans</p><p className="text-xl font-semibold">{loans.filter(x=>x.status==='active').length}</p></div></CardContent></Card>
  </div>
  <div className="mb-5 grid gap-3 md:grid-cols-2">
   <Card><CardHeader className="pb-2"><CardTitle className="text-sm">This month · {monthKey}</CardTitle></CardHeader><CardContent className="grid grid-cols-2 gap-3 text-sm"><div><p className="text-xs text-muted-foreground">Vehicle income</p><p className="font-semibold">{formatNPR(monthIncome)}</p></div><div><p className="text-xs text-muted-foreground">Operating costs</p><p className="font-semibold">{formatNPR(monthCosts)}</p></div><div className="col-span-2 border-t pt-2"><span className="text-xs text-muted-foreground">Net vehicle activity </span><strong>{formatNPR(monthIncome-monthCosts)}</strong></div></CardContent></Card>
   <Card><CardHeader className="pb-2"><CardTitle className="text-sm">This year · {yearKey}</CardTitle></CardHeader><CardContent className="grid grid-cols-2 gap-3 text-sm"><div><p className="text-xs text-muted-foreground">Vehicle income</p><p className="font-semibold">{formatNPR(yearIncome)}</p></div><div><p className="text-xs text-muted-foreground">Operating costs</p><p className="font-semibold">{formatNPR(yearCosts)}</p></div><div className="col-span-2 border-t pt-2"><span className="text-xs text-muted-foreground">Net vehicle activity </span><strong>{formatNPR(yearIncome-yearCosts)}</strong></div></CardContent></Card>
  </div>
  <Tabs value={tab} onValueChange={setTab}>
   <TabsList className="mb-4 grid h-auto w-full grid-cols-2 gap-1 sm:grid-cols-4"><TabsTrigger value="summary">Vehicle Summary</TabsTrigger><TabsTrigger value="running">Income & Expenses</TabsTrigger><TabsTrigger value="drivers">Driver & Charging</TabsTrigger><TabsTrigger value="finance">Loan & EMI</TabsTrigger></TabsList>
   <TabsContent value="summary" className="space-y-4">
    {canCreate && <Section title="Add vehicle"><form className="grid gap-3 sm:grid-cols-2 lg:grid-cols-3" onSubmit={e=>{e.preventDefault();void run(()=>addVehicle({data:{businessId,branchId:branch,registrationNumber:registration,makeModel:model,vehicleType:type as any,energyType:energy as any,openingOdometer:Number(opening),currentOdometer:Number(current),status:'active'}}),'Vehicle saved');setRegistration('');setModel('');}}>
     <Field label="Registration number"><Input required value={registration} onChange={e=>setRegistration(e.target.value)} placeholder="e.g. BA 2 PA 1234"/></Field>
     <Field label="Make / model"><Input required value={model} onChange={e=>setModel(e.target.value)} placeholder="e.g. Hyundai Creta"/></Field>
     <Field label="Branch"><select required className="h-10 rounded-md border bg-background px-3 text-sm" value={branch} onChange={e=>setBranch(e.target.value)}><option value="">Select branch</option>{d.branches.map(b=><option key={b.id} value={b.id}>{b.name}</option>)}</select></Field>
     <Field label="Vehicle type"><select className="h-10 rounded-md border bg-background px-3 text-sm" value={type} onChange={e=>setType(e.target.value)}>{['car','motorcycle','scooter','van','pickup','truck','other'].map(x=><option key={x}>{x}</option>)}</select></Field>
     <Field label="Fuel / energy"><select className="h-10 rounded-md border bg-background px-3 text-sm" value={energy} onChange={e=>setEnergy(e.target.value)}>{['petrol','diesel','electric','hybrid','cng','other'].map(x=><option key={x}>{x}</option>)}</select></Field>
     <Field label="Opening odometer"><Input type="number" min="0" step="0.1" value={opening} onChange={e=>setOpening(e.target.value)}/></Field>
     <Field label="Current odometer"><Input type="number" min="0" step="0.1" value={current} onChange={e=>setCurrent(e.target.value)}/></Field>
     <div className="flex items-end"><Button type="submit" disabled={!d.branches.length}><Plus className="mr-1 size-4"/>Add vehicle</Button></div>
    </form></Section>}
    <Section title="Registered vehicles">{vehicles.length?<div className="space-y-2">{vehicles.map(v=><div key={v.id} className="flex flex-wrap items-center justify-between gap-3 rounded-lg border p-3"><div><p className="font-semibold">{v.registration_number} · {v.make_model}</p><p className="text-xs text-muted-foreground">{v.vehicle_type} · {v.energy_type} · {Number(v.current_odometer).toLocaleString()} km</p></div><Badge variant={v.status==='active'?'default':'secondary'}>{v.status}</Badge></div>)}</div>:<p className="text-sm text-muted-foreground">No vehicles added yet.</p>}</Section>
   </TabsContent>
   <TabsContent value="running" className="space-y-4">
    {canCreate && <Section title="Record trip, fuel, charging or maintenance"><form className="grid gap-3 sm:grid-cols-2 lg:grid-cols-3" onSubmit={e=>{e.preventDefault();void run(()=>addActivity({data:{businessId,vehicleId:vehicle,driverId:activityDriver||null,activityType:activityType as any,activityDate,amount:Number(activityAmount||0),odometer:activityOdo?Number(activityOdo):null}}),'Vehicle activity recorded');setActivityAmount('');}}>
     <Field label="Vehicle"><select required className="h-10 rounded-md border bg-background px-3 text-sm" value={vehicle} onChange={e=>setVehicle(e.target.value)}><option value="">Select vehicle</option>{vehicles.map(v=><option key={v.id} value={v.id}>{v.registration_number} · {v.make_model}</option>)}</select></Field>
     <Field label="Activity"><select className="h-10 rounded-md border bg-background px-3 text-sm" value={activityType} onChange={e=>setActivityType(e.target.value)}>{['trip','income','fuel','charging','service','repair','other'].map(x=><option key={x}>{x}</option>)}</select></Field>
     <Field label="Date"><Input type="date" value={activityDate} onChange={e=>setActivityDate(e.target.value)} required/></Field>
     <Field label="Amount (NPR)"><Input type="number" min="0" step="0.01" value={activityAmount} onChange={e=>setActivityAmount(e.target.value)} required/></Field>
     <Field label="Odometer (km)"><Input type="number" min="0" step="0.1" value={activityOdo} onChange={e=>setActivityOdo(e.target.value)}/></Field>
     <Field label="Driver (optional)"><select className="h-10 rounded-md border bg-background px-3 text-sm" value={activityDriver} onChange={e=>setActivityDriver(e.target.value)}><option value="">Not assigned</option>{d.drivers.map(x=><option key={x.id} value={x.id}>{x.full_name}</option>)}</select></Field>
     <div className="flex items-end"><Button type="submit" disabled={!vehicles.length}><Plus className="mr-1 size-4"/>Save record</Button></div>
    </form></Section>}
    <Section title="Recent vehicle activity">{d.canPostAccounting&&<div className="mb-3 flex flex-wrap items-center gap-2"><Label htmlFor="vehicle-post-account">Post from</Label><select id="vehicle-post-account" className="h-9 rounded-md border bg-background px-3 text-sm" value={selectedPostingAccount} onChange={e=>setPostingAccount(e.target.value)}><option value="">Select account</option>{d.paymentAccounts.filter(x=>x.isActive).map(x=><option key={x.id} value={x.id}>{x.name} · {x.kind}</option>)}</select><span className="text-xs text-muted-foreground">Posting creates an immutable accounting voucher in the activity date's open period.</span></div>}{logs.length?<div className="space-y-2">{logs.slice(0,30).map(x=>{const eligible=['income','fuel','charging','service','repair','other'].includes(x.activity_type)&&Number(x.amount)>0;const posted=postedActivityIds.has(x.id);return <div key={x.id} className="flex flex-wrap items-center justify-between gap-2 border-b py-2 text-sm"><div><span>{vehicles.find(v=>v.id===x.vehicle_id)?.registration_number??'Vehicle'} · {x.activity_type} · {x.activity_date}</span><strong className="ml-3">{formatNPR(Number(x.amount))}</strong>{posted&&<Badge className="ml-2" variant="secondary">Posted to accounting</Badge>}</div>{d.canPostAccounting&&eligible&&!posted&&<Button size="sm" variant="outline" disabled={!selectedPostingAccount} onClick={()=>void run(()=>postActivity({data:{businessId,activityId:x.id,paymentAccountId:selectedPostingAccount}}),'Accounting voucher posted')}>Post to accounting</Button>}</div>})}</div>:<p className="text-sm text-muted-foreground">No running-cost or activity records yet.</p>}<p className="mt-3 text-xs text-muted-foreground">Trip-only logs are not posted. Vehicle income uses Other Income; fuel and charging use Transport Expense; service and repairs use Repairs & Maintenance; other costs use Operating Expense. Posting uses the selected named Bank, Wallet or Cash account. Loan EMI remains separate until principal/liability accounts are supported.</p></Section>
   </TabsContent>
   <TabsContent value="drivers" className="space-y-4">
    {canCreate && <Section title="Add driver"><form className="grid gap-3 sm:grid-cols-2 lg:grid-cols-3" onSubmit={e=>{e.preventDefault();void run(()=>addDriver({data:{businessId,fullName:driverName,phone:driverPhone||null,licenceNumber:licence||null}}),'Driver saved');setDriverName('');setDriverPhone('');setLicence('');}}>
     <Field label="Driver name"><Input required value={driverName} onChange={e=>setDriverName(e.target.value)}/></Field><Field label="Phone"><Input value={driverPhone} onChange={e=>setDriverPhone(e.target.value)}/></Field><Field label="Licence number"><Input value={licence} onChange={e=>setLicence(e.target.value)}/></Field><div className="flex items-end"><Button type="submit"><Plus className="mr-1 size-4"/>Add driver</Button></div>
    </form></Section>}
    <Section title="Driver register">{d.drivers.length?<div className="space-y-2">{d.drivers.map(x=><div key={x.id} className="rounded-lg border p-3"><p className="font-medium">{x.full_name}</p><p className="text-xs text-muted-foreground">{x.phone||'No phone'} · Licence: {x.licence_number||'Not entered'}</p></div>)}</div>:<p className="text-sm text-muted-foreground">No drivers added yet.</p>}</Section>
    <Section title="Charging and usage"><p className="text-sm text-muted-foreground">Use Income & Expenses to record EV charging, fuel, trips, service and repairs against each vehicle. Driver selection is available in each activity record.</p></Section>
   </TabsContent>
   <TabsContent value="finance" className="space-y-4">
    {canCreate && <Section title="Add vehicle loan"><form className="grid gap-3 sm:grid-cols-2 lg:grid-cols-3" onSubmit={e=>{e.preventDefault();void run(()=>addLoan({data:{businessId,vehicleId:loanVehicle,lender,principal:Number(principal),annualInterestRate:Number(rate),startDate:loanDate,emiAmount:Number(emi),nextDueDate:dueDate||null}}),'Vehicle loan saved');}}>
     <Field label="Vehicle"><select required className="h-10 rounded-md border bg-background px-3 text-sm" value={loanVehicle} onChange={e=>setLoanVehicle(e.target.value)}><option value="">Select vehicle</option>{vehicles.map(v=><option key={v.id} value={v.id}>{v.registration_number}</option>)}</select></Field>
     <Field label="Bank / lender"><Input required value={lender} onChange={e=>setLender(e.target.value)}/></Field><Field label="Principal amount (NPR)"><Input required type="number" min="1" value={principal} onChange={e=>setPrincipal(e.target.value)}/></Field><Field label="Annual interest (%)"><Input type="number" min="0" max="100" step="0.01" value={rate} onChange={e=>setRate(e.target.value)}/></Field><Field label="EMI amount (NPR)"><Input required type="number" min="1" value={emi} onChange={e=>setEmi(e.target.value)}/></Field><Field label="Loan start date"><Input required type="date" value={loanDate} onChange={e=>setLoanDate(e.target.value)}/></Field><Field label="Next EMI due"><Input type="date" value={dueDate} onChange={e=>setDueDate(e.target.value)}/></Field><div className="flex items-end"><Button type="submit" disabled={!vehicles.length}><Plus className="mr-1 size-4"/>Add loan</Button></div>
    </form></Section>}
    {canCreate && <Section title="Record EMI payment"><form className="grid gap-3 sm:grid-cols-2 lg:grid-cols-3" onSubmit={e=>{e.preventDefault();void run(()=>addPayment({data:{businessId,loanId:paymentLoan,paymentDate,amount:Number(paymentAmount),principalComponent:paymentPrincipal?Number(paymentPrincipal):null,interestComponent:paymentInterest?Number(paymentInterest):null}}),'EMI payment recorded');setPaymentAmount('');}}>
     <Field label="Loan"><select required className="h-10 rounded-md border bg-background px-3 text-sm" value={paymentLoan} onChange={e=>setPaymentLoan(e.target.value)}><option value="">Select loan</option>{loans.map(x=><option key={x.id} value={x.id}>{x.lender} · {vehicles.find(v=>v.id===x.vehicle_id)?.registration_number}</option>)}</select></Field><Field label="Payment date"><Input type="date" required value={paymentDate} onChange={e=>setPaymentDate(e.target.value)}/></Field><Field label="Amount (NPR)"><Input type="number" min="1" required value={paymentAmount} onChange={e=>setPaymentAmount(e.target.value)}/></Field><Field label="Principal component"><Input type="number" min="0" value={paymentPrincipal} onChange={e=>setPaymentPrincipal(e.target.value)}/></Field><Field label="Interest component"><Input type="number" min="0" value={paymentInterest} onChange={e=>setPaymentInterest(e.target.value)}/></Field><div className="flex items-end"><Button type="submit" disabled={!loans.length}>Record EMI</Button></div>
    </form></Section>}
    <Section title="Loan register">{loans.length?<div className="space-y-2">{loans.map(x=><div key={x.id} className="flex flex-wrap justify-between gap-2 rounded-lg border p-3"><div><p className="font-medium">{x.lender} · {vehicles.find(v=>v.id===x.vehicle_id)?.registration_number}</p><p className="text-xs text-muted-foreground">Principal {formatNPR(Number(x.principal))} · EMI {formatNPR(Number(x.emi_amount))} · Next due {x.next_due_date||'Not set'}</p></div><Badge>{x.status}</Badge></div>)}</div>:<p className="text-sm text-muted-foreground">No vehicle loans recorded.</p>}</Section>
   </TabsContent>
  </Tabs>
  <p className="mt-5 text-xs text-muted-foreground">Vehicle income and operating expenses can be posted through the existing accounting voucher workflow by an authorized accountant. EMI payments are recorded for tracking only and are not posted to the ledger until the correct loan-liability and interest-account treatment is configured. Posted vouchers remain immutable and must use the existing reversal workflow; vehicle-record correction controls are not yet available.</p>
 </main>;
}
