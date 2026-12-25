// Explicit offline endurance check. No upstream credentials, grants or calls.
import assert from 'node:assert/strict';
import {once} from 'node:events';
import {randomBytes} from 'node:crypto';
import {setTimeout as sleep} from 'node:timers/promises';
import {WebSocket} from 'ws';
import {createForegroundVercelServer} from '../preview-ctrader-host/read-data/foreground-vercel.mjs';
import {createForegroundTicketPorts} from '../preview-ctrader-host/read-data/foreground-read-tickets.mjs';

const deadline=AbortSignal.timeout(39000);
const lease=randomBytes(32).toString('base64url');
const owner={owner:'synthetic',account:7,symbol:1,lease,scope:'SCOPE_VIEW',demo:true,expires:Date.now()+60000};
let active=true,reads=0,runs=0,previous=null;
const rows=new Map();
const ports=createForegroundTicketPorts({
  verifyOwner:async()=>owner,
  verifyBinding:async record=>active&&record.lease===lease&&record.account===7,
  store:{
    read:async id=>{reads++;return rows.get(id)??null;},
    putOnce:async(id,value)=>{if(rows.has(id))return false;rows.set(id,value);return true;},
  },
});
const market={
  async assertSessionActive(id){assert.ok(active&&id===lease);},
  async stream(id,{deliver,signal}){
    assert.equal(id,lease);
    const stamp=Date.now();
    await deliver({quote:{timestamp:stamp,bid:1,ask:2,spread:1},
      gapUnverified:++runs>1,previousPublishedUtcMs:previous});
    previous=stamp;
    if(!signal.aborted)await once(signal,'abort');
  },
};
const host='tradelab-ctrader-preview-ro.vercel.app';
const server=createForegroundVercelServer({enabled:true,authorize:ports.authorize,market});
server.listen(0,'127.0.0.1');
await once(server,'listening',{signal:deadline});
const address='ws://127.0.0.1:'+server.address().port+'/v1/owner-read/quotes?symbol=1';
const grant=await ports.issue({ownerSession:'offline',account:7,symbol:1,signal:deadline});
const headers={Host:host,Authorization:'Bearer '+grant.ticket};
const clients=new Set();
async function open(){
  const ws=new WebSocket(address,{headers,followRedirects:false});
  clients.add(ws);
  const [raw]=await once(ws,'message',{signal:deadline});
  const frame=JSON.parse(raw);
  assert.equal(frame.type,'quote');
  assert.equal(frame.symbol,1);
  return {ws,frame};
}
try{
  const start=performance.now();
  const first=await open();
  assert.equal(first.frame.gapUnverified,false);
  const [reason]=await once(first.ws,'close',{signal:deadline});
  const elapsed=Math.round(performance.now()-start);
  assert.equal(reason,1012);
  assert.ok(elapsed>=24900&&elapsed<34000);
  await sleep(500);
  assert.ok(grant.expiresUtcMs>Date.now());
  const second=await open();
  assert.equal(second.frame.gapUnverified,true);
  assert.equal(second.frame.previousPublishedUtcMs,first.frame.timestamp);
  assert.ok(second.frame.timestamp>first.frame.timestamp);
  active=false;
  const [revoked]=await once(second.ws,'close',{signal:deadline});
  assert.equal(revoked,1008);
  assert.equal(await ports.authorize({...grant,signal:deadline}),null);
  assert.equal(rows.size,1);
  console.log('LOOPBACK_SYNTHETIC',JSON.stringify({elapsed,runs,reads,reason,revoked}));
}finally{
  for(const ws of clients)ws.terminate();
  server.closeAllConnections();
  server.close();
}
