import {useEffect,useState} from 'react';
import {Wifi,WifiOff} from 'lucide-react';

/** Network reachability only; this does not imply that server sync has completed. */
export function NetworkStatus(){
 const [online,setOnline]=useState(()=>typeof navigator==='undefined'?true:navigator.onLine);
 useEffect(()=>{
  const update=()=>setOnline(navigator.onLine);
  window.addEventListener('online',update);
  window.addEventListener('offline',update);
  return()=>{window.removeEventListener('online',update);window.removeEventListener('offline',update);};
 },[]);
 return <span role="status" aria-live="polite" aria-label={online?'Online. Server sync may still be pending.':'Offline. Changes are not being sent to the server.'} title={online?'Network available; server sync is separate.':'Offline. Server operations are unavailable.'} className={`network-status inline-flex h-8 shrink-0 items-center gap-1.5 rounded-full border px-2.5 text-xs font-medium ${online?'network-status-online border-border text-muted-foreground':'network-status-offline border-amber-500/40 bg-amber-500/10 text-amber-700 dark:text-amber-300'}`}>
  {online?<Wifi className="size-3.5"/>:<WifiOff className="size-3.5"/>}
  {online?'Online':'Offline'}
 </span>;
}
