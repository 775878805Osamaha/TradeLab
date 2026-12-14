const periods=Object.freeze({M1:[1,60000],M5:[5,300000],M15:[7,900000],H1:[9,3600000],H4:[10,14400000],D1:[12,86400000]});
const pos=n=>Number.isSafeInteger(n)&&n>0;
const finite=n=>typeof n==='number'&&Number.isFinite(n);
const reject=code=>{throw new Error(code)};

export function createDemoMarketReader({vault,demoChannel,now=Date.now}){
  if(!vault||!demoChannel)reject('market_config');
  const invoke=(session,fn)=>vault.use(session,({access,accountId})=>fn(Number(accountId),access));
  return {
    symbols(session){return invoke(session,async(account,access)=>{
      const rows=await demoChannel.symbols(account,access);
      if(!Array.isArray(rows)||rows.length>20000)reject('invalid_symbol_catalog');
      const seen=new Set();
      return rows.map(s=>{
        if(!pos(Number(s?.symbolId))||typeof s?.symbolName!=='string'||!s.symbolName||
           s.symbolName.length>140||seen.has(Number(s.symbolId)))reject('invalid_symbol_catalog');
        seen.add(Number(s.symbolId));
        return {id:Number(s.symbolId),name:s.symbolName};
      });
    });},
    details(session,symbol){
      if(!pos(symbol))reject('invalid_symbol');
      return invoke(session,async(account,access)=>{
        const s=await demoChannel.symbolDetails(account,access,symbol);
        if(Number(s?.symbolId)!==symbol)reject('wrong_symbol');
        return s;
      });
    },
    // UTC milliseconds. One page per bounded invocation; callers atomically
    // persist this page with its continuation before requesting the next.
    historyPage(session,{symbol,period,from,to,count=128},signal){
      if(!pos(symbol)||!Object.hasOwn(periods,period)||!pos(from)||!pos(to)||from>to||
         !pos(count)||count>128)reject('invalid_history_range');
      const [frame,ms]=periods[period];
      return invoke(session,async(account,access)=>{
        signal?.throwIfAborted();
        const latest=Math.min(to,now()-ms);
        if(latest<from)return {candles:[],nextTo:null,status:'range_has_no_closed_bars',uncertainGaps:[]};
        const p=await demoChannel.history(account,access,symbol,frame,from,latest,count,{older:true});
        signal?.throwIfAborted();
        if(!Array.isArray(p?.candles)||p.candles.length>count||typeof p.hasMore!=='boolean')
          reject('invalid_history_page');
        const rows=[], seen=new Map(), gaps=[];
        for(const b of p.candles){
          if(!pos(b?.timestamp)||b.timestamp%60000!==0||b.timestamp>latest||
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
          if(last&&row.timestamp-last.timestamp>ms)gaps.push({after:last.timestamp,before:row.timestamp});
          rows.push(row);
        }
        const edge=all[0]?.timestamp;
        // No empty response is claimed to prove listing-date completeness.
        const nextTo=edge!==undefined&&edge>from ? edge-1:null;
        return {candles:rows,nextTo,uncertainGaps:gaps,
          status:nextTo!==null?'continue':edge===undefined?'broker_empty_unverified':'range_lower_edge_reached'};
      });
    },
  };
}
