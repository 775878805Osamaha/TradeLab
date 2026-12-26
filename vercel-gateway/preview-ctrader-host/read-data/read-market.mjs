import {runDemoSpotStream} from './spot-stream.mjs';
import {createSpotObservation} from './spot-observation.mjs';
const minute=60000;
// ProtoOATrendbarPeriod. Session-calendar bars have no universal fixed width.
export const periods=Object.freeze({
  M1:[1,minute],M2:[2,2*minute],M3:[3,3*minute],M4:[4,4*minute],M5:[5,5*minute],
  M10:[6,10*minute],M15:[7,15*minute],M30:[8,30*minute],
  H1:[9,60*minute],H4:[10,240*minute],H12:[11,720*minute],
  D1:[12,null],W1:[13,null],MN1:[14,null],
});
const pos=n=>Number.isSafeInteger(n)&&n>0;
const finite=n=>typeof n==='number'&&Number.isFinite(n);
const reject=code=>{throw new Error(code)};

// Only equal provider IDs connect a symbol to its category and asset class.
const safeID=value=>typeof value==='number'&&pos(value)?value:
  typeof value==='string'&&/^[1-9][0-9]{0,15}$/.test(value)&&pos(Number(value))?Number(value):null;
export const validBrokerLabel=value=>typeof value==='string'&&value.length>0&&value.length<=80&&
  value===value.trim()&&!/[\u0000-\u001F\u007F-\u009F\u200E-\u200F\u202A-\u202E\u2066-\u2069]/u.test(value);
function keyed(rows,category){
  const result=new Map();
  if(!Array.isArray(rows)||rows.length>1024)return result;
  for(const row of rows){
    const id=safeID(row?.id);
    if(id===null)continue;
    if(result.has(id)){result.set(id,null);continue;}
    result.set(id,validBrokerLabel(row.name)?{name:row.name,
      ...(category?{assetClassId:safeID(row.assetClassId)}:{})}:null);
  }
  return result;
}
async function taxonomyFor(channel,account,access,signal){
  signal?.throwIfAborted();
  const settled=[null,null];
  let timer,abort;
  const cutoff=new Promise(resolve=>{
    abort=resolve;
    timer=setTimeout(resolve,900);
    signal?.addEventListener('abort',abort,{once:true});
  });
  try{
    await Promise.race([cutoff,Promise.all(['symbolCategories','assetClasses'].map(async (key,index)=>{
      try{settled[index]=await channel[key]?.(account,access)??null;}catch{}
    }))]);
    signal?.throwIfAborted();
    // A late sibling cannot erase completed metadata or mutate the result
    // after the shared 900ms budget; joins still require an exact category ID.
    return settled.slice();
  }finally{clearTimeout(timer);signal?.removeEventListener('abort',abort);}
}

export function createDemoMarketReader({vault,demoChannel,now=Date.now,confirmedCalendarThrough}){
  if(!vault||!demoChannel)reject('market_config');
  const invoke=(session,signal,fn)=>vault.use(session,({access,accountId})=>fn(Number(accountId),access),signal);
  return {
    symbols(session,{taxonomy=false,signal}={}){return invoke(session,signal,async(account,access)=>{
      signal?.throwIfAborted();
      const rows=await demoChannel.symbols(account,access);
      signal?.throwIfAborted();
      if(!Array.isArray(rows)||rows.length>20000)reject('invalid_symbol_catalog');
      const seen=new Set();
      const parsed=rows.map(s=>{
        if(!pos(Number(s?.symbolId))||typeof s?.symbolName!=='string'||!s.symbolName||
           s.symbolName.length>140||seen.has(Number(s.symbolId)))reject('invalid_symbol_catalog');
        seen.add(Number(s.symbolId));
        return {id:Number(s.symbolId),name:s.symbolName};
      });
      if(!taxonomy||!rows.some(row=>safeID(row.symbolCategoryId)!==null))return parsed;
      const [categories,classes]=await taxonomyFor(demoChannel,account,access,signal);
      signal?.throwIfAborted();
      const categoryById=keyed(categories,true),classById=keyed(classes,false);
      return parsed.map((row,index)=>{
        const category=categoryById.get(safeID(rows[index].symbolCategoryId));
        if(!category)return row;
        const assetClass=classById.get(category.assetClassId);
        return {...row,category:category.name,...(assetClass?{assetClass:assetClass.name}:{})};
      });
    });},
    details(session,symbol,signal){
      signal?.throwIfAborted();
      if(!pos(symbol))reject('invalid_symbol');
      return invoke(session,signal,async(account,access)=>{
        signal?.throwIfAborted();
        const s=await demoChannel.symbolDetails(account,access,symbol,signal);
        signal?.throwIfAborted();
        if(Number(s?.symbolId)!==symbol)reject('wrong_symbol');
        return s;
      });
    },
    stream(session,{symbol,assertOwner,deliver,signal}){
      return runDemoSpotStream({vault,channel:demoChannel,session,symbol,assertOwner,deliver,signal,now});
    },
    firstFreshQuote(session,symbol,signal,{withFreshness=false}={}){
      if(!pos(symbol))reject('invalid_symbol');
      return invoke(session,signal,async(account,access)=>{
        signal?.throwIfAborted();
        const details=await demoChannel.symbolDetails(account,access,symbol,signal);
        if(Number(details?.symbolId)!==symbol)reject('wrong_symbol');
        signal?.throwIfAborted();
        const freshnessMs=2000;
        const normalize=createSpotObservation({account,symbol,digits:details.digits,now,
          staleMs:freshnessMs,withFreshness:true});
        let unsubscribe,settled=false,timer,abort,pending=null;
        try {
          return await new Promise((resolve,rejectPromise)=>{
            function done(error,value){
              if(settled)return;
              settled=true;
              if(error)rejectPromise(error);else resolve(value);
            }
            abort=()=>done(Error('spot_cancelled'));
            signal?.addEventListener('abort',abort,{once:true});
            if(signal?.aborted)return abort();
            timer=setTimeout(()=>done(Error('spot_no_fresh_quote')),3000);
            function publish(candidate){
              const current=now();
              if(candidate&&candidate.quote.timestamp<=current&&current-candidate.oldestSideUtcMs<=freshnessMs)
                done(null,withFreshness?candidate:candidate.quote);
            }
            Promise.resolve().then(()=>{
              if(settled)return null;
              return demoChannel.subscribe(account,access,symbol,packet=>{
                if(settled)return;
                const candidate=normalize(packet);
                if(!candidate)return;
                if(unsubscribe)publish(candidate);
                else pending=candidate; // One snapshot until broker acknowledges.
              });
            }).then(close=>{
              if(settled){if(typeof close==='function')close();return;}
              if(typeof close!=='function')return done(Error('spot_subscription_failed'));
              unsubscribe=close;
              publish(pending);
              pending=null;
            }).catch(()=>done(Error('spot_subscription_failed')));
          });
        } finally {
          clearTimeout(timer);
          signal?.removeEventListener('abort',abort);
          if(unsubscribe)unsubscribe();
        }
      });
    },
    // UTC milliseconds. One page per bounded invocation; callers atomically
    // persist this page with its continuation before requesting the next.
    historyPage(session,{symbol,period,from,to,count=128},signal){
      if(!pos(symbol)||!Object.hasOwn(periods,period)||!pos(from)||!pos(to)||from>to||
         !pos(count)||count>128)reject('invalid_history_range');
      const [frame,ms]=periods[period];
      return invoke(session,signal,async(account,access)=>{
        signal?.throwIfAborted();
        const end=ms===null ? await confirmedCalendarThrough?.({accountId:account,symbol,period}) : now()-ms;
        if(!Number.isSafeInteger(end)||end>now())
          return {candles:[],nextTo:to,status:'calendar_confirmation_required',uncertainGaps:[]};
        const latest=Math.min(to,end);
        if(latest<from)return {candles:[],nextTo:null,status:'range_has_no_closed_bars',uncertainGaps:[]};
        const p=await demoChannel.history(account,access,symbol,frame,from,latest,count,{older:true,signal});
        signal?.throwIfAborted();
        if(!Array.isArray(p?.candles)||p.candles.length>count||typeof p.hasMore!=='boolean')
          reject('invalid_history_page');
        const rows=[], seen=new Map(), gaps=[];
        for(const b of p.candles){
          if(!pos(b?.timestamp)||b.timestamp%(ms??minute)!==0||b.timestamp>latest||
             ![b.open,b.high,b.low,b.close,b.volume].every(finite)||b.low<=0||b.volume<0||
             b.high<Math.max(b.open,b.close)||b.low>Math.min(b.open,b.close))
            reject('invalid_broker_candle');
          const row={timestamp:b.timestamp,open:b.open,high:b.high,low:b.low,close:b.close,volume:b.volume};
          if(seen.has(row.timestamp)){
            if(JSON.stringify(row)!==JSON.stringify(seen.get(row.timestamp)))reject('conflicting_broker_candle');
          }else seen.set(row.timestamp,row);
        }
        const all=[...seen.values()].sort((a,b)=>a.timestamp-b.timestamp);
        for(const row of all)if(row.timestamp>=from){
          const last=rows.at(-1);
          if(last&&ms!==null&&row.timestamp-last.timestamp>ms)gaps.push({after:last.timestamp,before:row.timestamp});
          rows.push(row);
        }
        const edge=all[0]?.timestamp;
        // No empty response is claimed to prove listing-date completeness.
        const nextTo=edge!==undefined&&edge>from ? edge-1:null;
        return {candles:rows,nextTo,uncertainGaps:gaps,
          status:nextTo!==null?'continue':edge===undefined?(p.hasMore?'broker_empty_truncated':'broker_empty_unverified'):'range_lower_edge_reached'};
      });
    },
  };
}
