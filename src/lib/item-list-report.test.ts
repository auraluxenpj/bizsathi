import {describe,it,expect} from 'vitest';
import {buildBusinessReport,type BusinessSnapshot,type ItemListVariant,type InventoryCostEventSnapshot} from './business-reports';
import type {ReportInput} from './accounting';
const filter:ReportInput={businessId:'b',from:'2026-12-01',to:'2026-12-04',view:'itemlist',account:'all',page:1,export:false,stockStatus:'all'};
const snapshot:BusinessSnapshot={timezone:'Asia/Kathmandu',currency:'NPR',journals:[],documents:[],payments:[],vouchers:[],counters:[],parties:[],branches:[{id:'br',name:'Main'}],periods:[],users:[],variants:[{id:'v',business_id:'b',name:'Kurti',sku:'SKU-1',unit:'pcs',reorder_level:'2',is_active:true}],movements:[{id:'m',business_id:'b',branch_id:'br',variant_id:'v',quantity:'5',kind:'receive',reference:'OPEN',reason:'Opening',actor_id:'u',created_at:'2026-12-01T00:00:00Z',movement_date:'2026-12-01',source_id:'m',source_type:'stock'}]};
const variant:ItemListVariant={id:'v',business_id:'b',name:'Kurti',sku:'SKU-1',barcode:'12345',unit:'pcs',selling_price:'1500',mrp:'1800',wholesale_price:'1200',reorder_level:'2',is_active:true,category:'Kurti Set',purchase_price:'900'};
const cost=(quantity='5',value='4500',status:'valued'|'unvalued'|'blocked'='valued'):InventoryCostEventSnapshot=>({business_id:'b',branch_id:'br',variant_id:'v',event_type:'opening',quantity_delta:quantity,value_delta:value,unit_cost:'900',valuation_status:status,event_date:'2026-12-01',event_at:'2026-12-01T00:00:00Z',source_id:'m'});
// Regression coverage for safe valuation display and catalogue filters.
describe('Item List Report',()=>{
 it('shows verified inventory value only when cost quantity reconciles',()=>{
  const good=buildBusinessReport(snapshot,filter,[],new Map(),true,[cost()],[variant]);
  expect(good.rows[0]).toMatchObject({Product:'Kurti',Category:'Kurti Set',SKU:'SKU-1',Barcode:'12345','On hand':'5.000','Purchase price':'900.00','Inventory value':'4500.00'});
  const mismatch=buildBusinessReport(snapshot,filter,[],new Map(),true,[cost('4')],[variant]);
  expect(mismatch.rows[0]).not.toHaveProperty('Inventory value');
  expect(mismatch.notice).toMatch(/Inventory value is hidden/);
  const unvalued=buildBusinessReport(snapshot,filter,[],new Map(),true,[cost('5','4500','unvalued')],[variant]);
  expect(unvalued.rows[0]).not.toHaveProperty('Inventory value');
 });
 it('hides purchase cost without cost permission and supports category and stock filters',()=>{
  const noCost=buildBusinessReport(snapshot,filter,[],new Map(),false,[cost()],[variant]);
  expect(noCost.rows[0]).not.toHaveProperty('Purchase price');
  expect(buildBusinessReport(snapshot,{...filter,category:'Sarees'},[],new Map(),false,[cost()],[variant]).rows).toHaveLength(0);
  expect(buildBusinessReport(snapshot,{...filter,stockStatus:'low_stock'},[],new Map(),false,[cost()],[variant]).rows).toHaveLength(0);
  expect(buildBusinessReport(snapshot,{...filter,stockStatus:'in_stock'},[],new Map(),false,[cost()],[variant]).rows).toHaveLength(1);
 });
});
