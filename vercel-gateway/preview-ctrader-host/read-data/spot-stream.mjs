import {setTimeout as sleep} from 'node:timers/promises';
import {createSpotObservation} from './spot-observation.mjs';

const fail=code=>{throw Error(code)};
const freshnessMs=2000;

// A bounded live quote snapshot feed, not a lossless historical tick stream.
// One mailbox prevents a slow consumer from growing memory. Quotes during
// recovery are not published as if the gap were recovered historical data.
export async function runDemoSpotStream({vault,channel,session,symbol,assertOwner,deliver,signal,
  now=Date.now,maxReconnects=4,idleMs=8000,connectMs=12000,delay=(ms,s)=>sleep(ms,undefined,{signal:s})}){
  if(!Number.isSafeInteger(symbol)||symbol<=0||!signal||typeof assertOwner!=='function'||
    typeof deliver!=='function'||!Number.isInteger(maxReconnects)||maxReconnects<0||maxReconnects>6||
    !Number.isInteger(idleMs)||idleMs<50||idleMs>30000||!Number.isInteger(connectMs)||connectMs<50||connectMs>20000)
    fail('stream_config');
  let prior=null,reconnects=0,publicationCount=0,coalesced=0;
  while(!signal.aborted){
    await assertOwner();
    const generation=reconnects;
    let unsubscribe, waiter, resolveClosed, pending=null, closed=false, idle, connectTimer, abort, connected=false;
    const stop=()=>{
      closed=true;pending=null;clearTimeout(idle);clearTimeout(connectTimer);resolveClosed?.(null);
      if(waiter){const wake=waiter;waiter=null;wake();}
    };
    function arm(){clearTimeout(idle);idle=setTimeout(stop,idleMs);}
    abort=()=>stop();
    signal.addEventListener('abort',abort,{once:true});
    if(signal.aborted)abort();
    try{
      const opened=vault.use(session,async({access,accountId})=>{
        if(closed||signal.aborted)return null;
        const account=Number(accountId);
        const spec=await channel.symbolDetails(account,access,symbol,signal);
        if(closed||signal.aborted)return null;
        if(Number(spec?.symbolId)!==symbol)fail('spot_symbol_mismatch');
        const normalize=createSpotObservation({account,symbol,digits:spec.digits,now,
          staleMs:freshnessMs,withFreshness:true});
        return channel.subscribeWithLifecycle(account,access,symbol,packet=>{
          if(closed||signal.aborted)return;
          const q=normalize(packet);
          if(!q||(prior!==null&&q.quote.timestamp<prior))return;
          if(connected)arm();
          if(pending)coalesced++;
          pending=q;
          if(waiter){const wake=waiter;waiter=null;wake();}
        },stop);
      },signal);
      // Retire a late successful subscription after timeout or abort.
      opened.then(close=>{if(closed&&typeof close==='function')close();},()=>{});
      const connection=await Promise.race([
        opened,
        new Promise(resolve=>{connectTimer=setTimeout(()=>{stop();resolve(null);},connectMs);
          resolveClosed=resolve;if(closed)resolve(null);}),
      ]);
      clearTimeout(connectTimer);resolveClosed=null;
      if(typeof connection==='function'&&!closed){
        unsubscribe=connection;connected=true;arm();
      }else stop();
      while(!closed&&!signal.aborted){
        if(!pending){await new Promise(resolve=>{waiter=resolve;});continue;}
        const {quote:next,oldestSideUtcMs}=pending;pending=null;
        await assertOwner();
        // The owner check takes time. Do not send a stale quote or old socket event.
        if(closed||signal.aborted)break;
        const stamp=now();
        if(next.timestamp>stamp||stamp-oldestSideUtcMs>freshnessMs||
           (prior!==null&&next.timestamp<prior))continue;
        await deliver({quote:next,generation,previousPublishedUtcMs:prior,
          gapUnverified:generation>0&&publicationCount>0,coalesced});
        prior=next.timestamp;publicationCount++;
      }
    }catch(e){
      // Auth failures and consumer errors are terminal; only known transient
      // transport failures can re-subscribe.
      if(!signal.aborted&&!['ctrader_subscription_retired','ctrader_subscription_not_connected','cTrader connection closed',
        'ctrader_socket_connection_failed','ctrader_read_request_rejected'].includes(e?.message))throw e;
    }finally{
      stop();signal.removeEventListener('abort',abort);unsubscribe?.();
    }
    if(signal.aborted||reconnects>=maxReconnects)break;
    try{await delay(Math.min(8000,500*2**reconnects),signal);}
    catch(e){if(signal.aborted)break;throw e;}
    reconnects++;
  }
  return {publicationCount,reconnects,coalesced};
}
