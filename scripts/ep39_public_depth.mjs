// Public read-only observation. No tokens, orders, user channels or fallback data.
import {writeFileSync} from 'node:fs';
const sources = {
  binance: 'wss://data-stream.binance.vision/stream?streams=btcusdt@depth20',
  hyperliquid: 'wss://api.hyperliquid.xyz/ws'
};
function read(source, epoch) {
  return new Promise(resolve => {
    const start = Date.now(), rows = [];
    const socket = new WebSocket(sources[source]);
    let done = false, last = 0, duplicates = 0, previous;
    const finish = reason => {
      if (done) return;
      done = true;
      clearTimeout(timer);
      socket.close();
      const span = rows.length ? rows.at(-1).available - rows[0].available : 0;
      resolve({source, epoch, start, end:Date.now(), reason, duplicates, rows,
        qualified: reason === 'window' && span >= 10000 && rows.length >= 8 &&
        rows.every((r,i)=>!i || r.available-rows[i-1].available < 4000)});
    };
    const timer = setTimeout(()=>finish('window'), 20000);
    socket.onopen = () => {
      if (source === 'hyperliquid') socket.send(JSON.stringify({method:'subscribe',
        subscription:{type:'l2Book', coin:'BTC'}}));
    };
    socket.onerror = ()=>finish('transport-error');
    socket.onclose = ()=>finish('closed');
    socket.onmessage = event => {
      const received = Date.now();
      if (done) return;
      try {
        if (typeof event.data !== 'string' || event.data.length > 8192) throw Error();
        const msg = JSON.parse(event.data), d = msg.data;
        const hl = source === 'hyperliquid';
        if (hl && msg.channel === 'subscriptionResponse') return;
        if (hl ? msg.channel !== 'l2Book' || d.coin !== 'BTC' :
            msg.stream !== 'btcusdt@depth20') throw Error();
        const id = hl ? d.time : d.lastUpdateId;
        if (!Number.isSafeInteger(id) || id <= 0 || id < last ||
            hl && (received-id >= 4000 || id > received+500)) throw Error();
        const sides = hl ? d.levels.map(s=>s.map(r=>[r.px,r.sz])) : [d.bids,d.asks];
        if (sides.length !== 2 || sides.some((s,k)=>!s.length || s.length>20 ||
            s.some((r,i)=>r.length!==2 || r.some(x=>typeof x!=='string' ||
                !/^[0-9]{1,18}(\.[0-9]{1,8})?$/.test(x) || !(+x>0)) ||
                i && (k ? +r[0]<=+s[i-1][0] : +r[0]>=+s[i-1][0]))) ||
            +sides[0][0][0]>=+sides[1][0][0]) throw Error();
        const serialized=JSON.stringify(sides);
        if(id===last) {
          if(previous!==serialized) throw Error();
          duplicates++;
          return;
        }
        last=id; previous=serialized;
        rows.push({id,received,available:Date.now(),eventTime:hl?id:null,
          bid:sides[0][0][0],ask:sides[1][0][0],levels:sides.map(s=>s.length)});
        if(rows.length>=120)finish('capacity');
      } catch { finish('invalid-or-stale'); }
    };
  });
}
const report = await Promise.all(Object.keys(sources).map(async source=>{
  const first=await read(source,1);
  if(!first.qualified) return {source,first,qualified:false};
  const second=await read(source,2);
  return {source,first,second,qualified:second.qualified &&
    second.rows[0].id>first.rows.at(-1).id};
}));
writeFileSync(process.argv[2],JSON.stringify(report,null,2)+'\n');
for(const r of report) console.log(r.source,r.first.reason,r.first.rows.length,r.qualified);
