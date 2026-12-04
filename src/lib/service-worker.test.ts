// @vitest-environment node
import {readFileSync} from 'node:fs';
import {runInNewContext} from 'node:vm';
import {afterEach,expect,it,vi} from 'vitest';

type Listener=(event:any)=>void;
const publicShellHtml='<html><head><meta name="bizsathi-pwa-shell" content="public-static-v1"/></head><body></body></html>';
function workerHarness(){
 const listeners=new Map<string,Listener>();
 const stores=new Map<string,Map<string,unknown>>();
 const cacheFor=(name:string)=>{
  if(!stores.has(name))stores.set(name,new Map());
  const store=stores.get(name)!;
  return {
   addAll:vi.fn(async(urls:string[])=>{for(const url of urls)store.set(url,{cached:url});}),
   match:vi.fn(async(request:any)=>store.get(typeof request==='string'?request:request.url)),
   put:vi.fn(async(request:any,response:unknown)=>{store.set(typeof request==='string'?request:request.url,response);}),
  };
 };
 const caches={
  open:vi.fn(async(name:string)=>cacheFor(name)),
  match:vi.fn(async(request:any)=>{for(const store of stores.values()){const hit=store.get(typeof request==='string'?request:request.url);if(hit)return hit;}return undefined;}),
  keys:vi.fn(async()=>[...stores.keys()]),
  delete:vi.fn(async(name:string)=>stores.delete(name)),
 };
 const self={location:{origin:'https://bizsathi.example'},clients:{claim:vi.fn(async()=>{})},skipWaiting:vi.fn(async()=>{}),addEventListener:(name:string,listener:Listener)=>listeners.set(name,listener)};
 const fetchMock=vi.fn(async()=>({ok:true,type:'basic',headers:{get:()=> 'text/html'},clone(){return this;},text:async()=>publicShellHtml}));
 const source=readFileSync(new URL('../../public/sw.js',import.meta.url),'utf8');
 runInNewContext(source,{self,caches,fetch:fetchMock,URL,Promise});
 return {listeners,caches,stores,fetchMock};
}
function request(url:string,mode='cors',method='GET'){return {url,mode,method};}

afterEach(()=>vi.restoreAllMocks());

it('pre-caches public identity assets and only the marked empty app shell',async()=>{
 const h=workerHarness();let completion:Promise<unknown>|undefined;
 h.listeners.get('install')?.({waitUntil:(p:Promise<unknown>)=>{completion=p;}});
 await completion;
 const store=h.stores.get('bizsathi-static-v4')!;
 expect([...store.keys()]).toEqual(['/offline.html','/manifest.webmanifest','/icons/bizsathi-icon.svg','/brand/bizsathi-logo.svg','/_shell.html']);
 expect(h.fetchMock).toHaveBeenCalledWith('/_shell.html',{cache:'reload'});
});

it('does not cache unmarked or user-rendered HTML as the public shell',async()=>{
 const h=workerHarness();
 h.fetchMock.mockResolvedValueOnce({ok:true,type:'basic',headers:{get:()=> 'text/html'},clone(){return this;},text:async()=>'<html><body><main>Private workspace</main></body></html>'});
 let completion:Promise<unknown>|undefined;
 h.listeners.get('install')?.({waitUntil:(p:Promise<unknown>)=>{completion=p;}});
 await completion;
 expect(h.stores.get('bizsathi-static-v4')?.has('/_shell.html')).toBe(false);
});

it('never intercepts POSTs or authenticated API, auth, storage and RPC requests',()=>{
 const h=workerHarness();
 for(const req of [
  request('https://bizsathi.example/rest/v1/products'),
  request('https://bizsathi.example/auth/v1/user'),
  request('https://bizsathi.example/storage/v1/object/private'),
  request('https://bizsathi.example/api/private'),
  request('https://bizsathi.example/rpc/post_sale'),
  request('https://bizsathi.example/rest/v1/products','cors','POST'),
 ]){
  let intercepted=false;
  h.listeners.get('fetch')?.({request:req,respondWith:()=>{intercepted=true;}});
  expect(intercepted).toBe(false);
 }
});

it('prefers the cached public app shell when a navigation request fails',async()=>{
 const h=workerHarness();
 const shell={html:'public app shell'};
 h.stores.set('bizsathi-static-v4',new Map([['/_shell.html',shell],['/offline.html',{html:'offline page'}]]));
 h.fetchMock.mockRejectedValueOnce(new Error('offline'));
 let response:Promise<unknown>|undefined;
 h.listeners.get('fetch')?.({request:request('https://bizsathi.example/dashboard','navigate'),respondWith:(p:Promise<unknown>)=>{response=p;}});
 await expect(response).resolves.toBe(shell);
});

it('falls back to the branded offline page when the app shell is not cached',async()=>{
 const h=workerHarness();
 const fallback={html:'offline page'};
 h.stores.set('bizsathi-static-v4',new Map([['/offline.html',fallback]]));
 h.fetchMock.mockRejectedValueOnce(new Error('offline'));
 let response:Promise<unknown>|undefined;
 h.listeners.get('fetch')?.({request:request('https://bizsathi.example/dashboard','navigate'),respondWith:(p:Promise<unknown>)=>{response=p;}});
 await expect(response).resolves.toBe(fallback);
});

it('caches same-origin build assets without caching navigational HTML',async()=>{
 const h=workerHarness();let response:Promise<unknown>|undefined;
 h.listeners.get('fetch')?.({request:request('https://bizsathi.example/assets/app.js'),respondWith:(p:Promise<unknown>)=>{response=p;}});
 await response;
 expect(h.fetchMock).toHaveBeenCalledTimes(1);
 expect(h.stores.get('bizsathi-static-v4')?.has('https://bizsathi.example/assets/app.js')).toBe(true);
 let navigationIntercepted=false;
 h.listeners.get('fetch')?.({request:request('https://bizsathi.example/dashboard','navigate'),respondWith:()=>{navigationIntercepted=true;}});
 expect(navigationIntercepted).toBe(true);
 expect(h.stores.get('bizsathi-static-v4')?.has('https://bizsathi.example/dashboard')).toBe(false);
});

it('serves a previously cached build asset without attempting a network request offline',async()=>{
 const h=workerHarness();
 const cachedAsset={body:'cached app module'};
 h.stores.set('bizsathi-static-v4',new Map([['https://bizsathi.example/assets/app.js',cachedAsset]]));
 h.fetchMock.mockRejectedValueOnce(new Error('offline'));
 let response:Promise<unknown>|undefined;
 h.listeners.get('fetch')?.({request:request('https://bizsathi.example/assets/app.js'),respondWith:(p:Promise<unknown>)=>{response=p;}});
 await expect(response).resolves.toBe(cachedAsset);
 expect(h.fetchMock).not.toHaveBeenCalled();
});
