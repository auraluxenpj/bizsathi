import {reportViews} from './business-reports';
import type {ReportInput} from './accounting';

export type ReportSearch={view?:ReportInput['view']|undefined;business?:string|undefined;branch?:string|undefined;from?:string|undefined;to?:string|undefined;focus?:string|undefined;category?:string|undefined;stockStatus?:ReportInput['stockStatus']|undefined};
export function validateReportSearch(s:Record<string,unknown>):ReportSearch{
 const text=(key:string)=>typeof s[key]==='string'?s[key] as string:undefined;
 const view=reportViews.find(([id])=>id===s['view'])?.[0];
 const stockStatus=['all','in_stock','low_stock','out_of_stock'].includes(text('stockStatus')??'')?text('stockStatus') as ReportInput['stockStatus']:undefined;
 return{view,business:text('business'),branch:text('branch'),from:text('from'),to:text('to'),focus:text('focus'),category:text('category'),stockStatus};
}
export function reportToday(){return new Intl.DateTimeFormat('en-CA',{timeZone:'Asia/Kathmandu',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());}
export function validReportDates(from:string,to:string){const valid=(v:string)=>/^\d{4}-\d{2}-\d{2}$/.test(v)&&Number.isFinite(Date.parse(v+'T00:00:00Z'))&&new Date(v+'T00:00:00Z').toISOString().slice(0,10)===v;return valid(from)&&valid(to)&&from<=to;}