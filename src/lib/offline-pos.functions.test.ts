import {beforeEach,describe,it,expect,vi} from 'vitest';

const mocks=vi.hoisted(()=>({setHeader:vi.fn()}));
vi.mock('@tanstack/react-start',()=>({
  createServerFn:()=>({
    middleware(){return this;},
    inputValidator(){return this;},
    handler(fn:unknown){return fn;},
  }),
}));
vi.mock('@tanstack/react-start/server',()=>({setResponseHeader:mocks.setHeader}));
vi.mock('@/integrations/supabase/auth-middleware',()=>({requireSupabaseAuth:{}}));

import {checkOfflineSale,getOfflinePosCache} from './offline-pos.functions';

const invoke=(fn:unknown,args:unknown)=> (fn as (input:unknown)=>Promise<unknown>)(args);

const user='11111111-1111-4111-8111-111111111111';
const business='22222222-2222-4222-8222-222222222222';
const branch='33333333-3333-4333-8333-333333333333';
const product='44444444-4444-4444-8444-444444444444';
const period='66666666-6666-4666-8666-666666666666';
const sale='55555555-5555-4555-8555-555555555555';
const request={
  id:sale,businessId:business,branchId:branch,periodId:period,
  date:'2026-12-04',kind:'sale' as const,status:'confirmed' as const,sourceId:null,partyId:null,
  reference:'OFFLINE-TEST-1',mobile:'9841234567',
  lines:[{variantId:product,quantity:2,price:100,discount:0,taxRate:0}],
  payments:[{id:'77777777-7777-4777-8777-777777777777',method:'bank' as const,amount:200,reference:'TEST-TXN',sessionId:null}],
};

function fakeSupabase(options:{
  roles?:Record<string,unknown>;
  rows?:Record<string,unknown>;
  singles?:Record<string,unknown>;
  saleRow?:unknown;
}={}){
  const calls:Array<{table:string,method:string,args:unknown[]}>=[];
  const resultFor=(table:string)=>{
    if(table==='commerce_documents'&&options.saleRow!==undefined)return options.saleRow;
    return options.rows?.[table]??[];
  };
  const supabase={
    calls,
    rpc:vi.fn(async(name:string,args:unknown)=>({data:options.roles?.[name]??true,error:null})),
    from:vi.fn((table:string)=>{
      const filters:Array<[string,unknown]>=[];
      const result=resultFor(table);
      const query={
        select(...args:unknown[]){calls.push({table,method:'select',args});return this;},
        eq(column:string,value:unknown){filters.push([column,value]);calls.push({table,method:'eq',args:[column,value]});return this;},
        order(...args:unknown[]){calls.push({table,method:'order',args});return this;},
        range(...args:unknown[]){calls.push({table,method:'range',args});return Promise.resolve({data:result,error:null});},
        single(){return Promise.resolve({data:options.singles?.[table]??result,error:null});},
        maybeSingle(){return Promise.resolve({data:result,error:null});},
        then(resolve:(value:unknown)=>unknown,reject?:(reason:unknown)=>unknown){return Promise.resolve({data:result,error:null}).then(resolve,reject);},
      };
      return query;
    }),
  };
  return supabase;
}

describe('authenticated offline POS server handlers',()=>{
  beforeEach(()=>mocks.setHeader.mockReset());

  it('denies the offline cache when the user lacks staff role',async()=>{
    const db=fakeSupabase({roles:{has_business_role:false}});
    const result=await invoke(getOfflinePosCache,{data:{businessId:business,branchId:branch},context:{supabase:db,userId:user}});
    expect(result).toEqual({ok:false,reason:'Sale access is no longer available. Encrypted drafts are retained.'});
    expect(db.from).not.toHaveBeenCalled();
    expect(mocks.setHeader).toHaveBeenCalledWith('Cache-Control','no-store');
  });

  it('denies the offline cache when branch access is revoked',async()=>{
    const db=fakeSupabase({roles:{has_business_role:true,can_access_branch:false}});
    const result=await invoke(getOfflinePosCache,{data:{businessId:business,branchId:branch},context:{supabase:db,userId:user}});
    expect(result.ok).toBe(false);
    expect(db.from).not.toHaveBeenCalled();
    expect(db.rpc).toHaveBeenCalledWith('can_access_branch',{_business_id:business,_branch_id:branch});
  });

  it('refuses an inactive branch and never reads products for it',async()=>{
    const db=fakeSupabase({
      singles:{branches:{id:branch,name:'Closed branch',is_active:false},business_settings:{currency:'NPR',vat_registered:false,vat_rate:0}},
      rows:{financial_periods:[]},
    });
    const result=await invoke(getOfflinePosCache,{data:{businessId:business,branchId:branch},context:{supabase:db,userId:user}});
    expect(result).toEqual({ok:false,reason:'Branch is inactive. Encrypted drafts are retained.'});
    expect(db.from).toHaveBeenCalledTimes(3);
    expect(db.from).not.toHaveBeenCalledWith('product_variants');
  });

  it('builds only an authenticated user/business/branch-scoped cache',async()=>{
    const db=fakeSupabase({
      singles:{
        branches:{id:branch,name:'Test branch',is_active:true},
        business_settings:{currency:'NPR',vat_registered:false,vat_rate:0},
      },
      rows:{
        financial_periods:[{id:period,name:'Open',start_date:'2026-01-01',end_date:'2026-12-31'}],
        product_variants:[{id:product,name:'Large',sku:'SKU-1',barcode:'123',selling_price:100,products:{name:'Kurti',is_active:true}}],
        stock_movements:[{id:'1',variant_id:product,quantity:5}],
        commerce_stock_movements:[{id:'2',variant_id:product,quantity:-1}],
      },
    });
    const result=await invoke(getOfflinePosCache,{data:{businessId:business,branchId:branch},context:{supabase:db,userId:user}});
    expect(result.ok).toBe(true);
    expect(result.cache).toMatchObject({
      userId:user,businessId:business,branchId:branch,branchName:'Test branch',
      currency:'NPR',products:[{id:product,name:'Kurti · Large',sku:'SKU-1',barcode:'123',price:100,stock:4}],
      periods:[{id:period,name:'Open',start:'2026-01-01',end:'2026-12-31'}],
    });
    expect(db.rpc).toHaveBeenCalledWith('has_business_role',{_business_id:business,_min_role:'staff'});
    expect(db.rpc).toHaveBeenCalledWith('can_access_branch',{_business_id:business,_branch_id:branch});
    for(const table of ['branches','product_variants','stock_movements','commerce_stock_movements']){
      expect(db.calls.filter(call=>call.table===table&&call.method==='eq')).toEqual(expect.arrayContaining([
        expect.objectContaining({args:['business_id',business]}),
      ]));
    }
    expect(db.calls.filter(call=>call.table==='stock_movements'&&call.method==='eq')).toEqual(expect.arrayContaining([
      expect.objectContaining({args:['branch_id',branch]}),
    ]));
  });

  it('returns null when the immutable sale identifier has no confirmed document yet',async()=>{
    const db=fakeSupabase({saleRow:null});
    const result=await invoke(checkOfflineSale,{data:request,context:{supabase:db,userId:user}});
    expect(result).toBeNull();
    expect(mocks.setHeader).toHaveBeenCalledWith('Cache-Control','no-store');
  });

  it('confirms only the same actor, business, branch and exact original sale request',async()=>{
    const db=fakeSupabase({saleRow:{id:sale,status:'confirmed',kind:'sale',actor_id:user,request}});
    const result=await invoke(checkOfflineSale,{data:request,context:{supabase:db,userId:user}});
    expect(result).toEqual({id:sale});
    expect(db.calls.filter(call=>call.table==='commerce_documents'&&call.method==='eq')).toEqual(expect.arrayContaining([
      expect.objectContaining({args:['business_id',business]}),
      expect.objectContaining({args:['branch_id',branch]}),
      expect.objectContaining({args:['id',sale]}),
    ]));
  });

  it('rejects a matching identifier owned by a different actor',async()=>{
    const db=fakeSupabase({saleRow:{id:sale,status:'confirmed',kind:'sale',actor_id:'88888888-8888-4888-8888-888888888888',request}});
    await expect(invoke(checkOfflineSale,{data:request,context:{supabase:db,userId:user}})).rejects.toThrow('different document');
  });

  it('rejects a confirmed identifier when the stored request payload differs',async()=>{
    const db=fakeSupabase({saleRow:{id:sale,status:'confirmed',kind:'sale',actor_id:user,request:{...request,reference:'ALTERED'}}});
    await expect(invoke(checkOfflineSale,{data:request,context:{supabase:db,userId:user}})).rejects.toThrow('different document');
  });

  it('rejects an identifier that points to a non-sale or non-confirmed record',async()=>{
    for(const row of [
      {id:sale,status:'draft',kind:'sale',actor_id:user,request},
      {id:sale,status:'confirmed',kind:'purchase',actor_id:user,request},
    ]){
      const db=fakeSupabase({saleRow:row});
      await expect(invoke(checkOfflineSale,{data:request,context:{supabase:db,userId:user}})).rejects.toThrow('different document');
    }
  });
});
