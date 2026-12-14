import test from 'node:test';
import assert from 'node:assert/strict';
import {once} from 'node:events';
import {get} from 'node:http';
import {WebSocket} from 'ws';
import {createForegroundVercelServer} from './foreground-vercel.mjs';
const host='tradelab-ctrader-preview-ro.vercel.app';
const ticket='T'.repeat(43),lease='L'.repeat(43);
const headers={Host:host,Authorization:'Bearer '+ticket};
async function start(t,config){
  const s=createForegroundVercelServer(config);
  s.listen(0,'127.0.0.1');await once(s,'listening');
  t.after(()=>{s.closeAllConnections();s.close();});
  return '127.0.0.1:'+s.address().port;
}
test('disabled deployment refuses websocket without consulting admission',async t=>{
  const endpoint=await start(t,{authorize:()=>assert.fail()});
  const ws=new WebSocket('ws://'+endpoint+'/v1/owner-read/quotes?symbol=7',{headers});
  const [,r]=await once(ws,'unexpected-response');assert.equal(r.statusCode,404);
  r.resume();
});
test('foreground socket reconnects with no server state and authenticated history recovers only provider page',async t=>{
  let authorized=true, runs=0;
  const config={enabled:true,lifeMs:170,checkMs:50,
    authorize:async req=>authorized&&req.ticket===ticket&&req.symbol===7?{lease}:null,
    market:{
      assertSessionActive:async id=>{assert.equal(id,lease);if(!authorized)throw Error('revoked');},
      stream:async (_lease,{deliver,signal})=>{
        runs++;
        await deliver({quote:{timestamp:10000*runs,bid:10,ask:11,spread:1},
          gapUnverified:runs>1,previousPublishedUtcMs:runs>1?10000:null});
        if(!signal.aborted)await once(signal,'abort');
      },
      historyPage:async (_lease,{symbol,period,from,to})=>{
        assert.deepEqual([symbol,period,from,to],[7,'M1',60000,120000]);
        return {candles:[{timestamp:60000,open:10,high:11,low:9,close:10,volume:1}],
          nextTo:null,uncertainGaps:[],status:'range_lower_edge_reached'};
      },
    }};
  const endpoint=await start(t,config);
  const open=target=>new WebSocket('ws://'+target+'/v1/owner-read/quotes?symbol=7',{headers});
  const first=open(endpoint);
  const [raw]=await once(first,'message');
  assert.deepEqual(JSON.parse(raw),{type:'quote',symbol:7,timestamp:10000,bid:10,ask:11,spread:1,
    gapUnverified:false,previousPublishedUtcMs:null});
  const [code]=await once(first,'close');assert.equal(code,1012);
  const secondEndpoint=await start(t,config);
  const second=open(secondEndpoint);
  const [recovered]=await once(second,'message');
  assert.equal(JSON.parse(recovered).gapUnverified,true);
  const history=()=>new Promise((resolve,reject)=>get('http://'+secondEndpoint+'/v1/owner-read/history?symbol=7&period=M1&from=60000&to=120000',{headers},resolve).once('error',reject));
  const response=await history();
  assert.equal(response.statusCode,200);
  const chunks=[];for await(const chunk of response)chunks.push(chunk);
  assert.deepEqual(JSON.parse(Buffer.concat(chunks)).candles.map(row=>row.timestamp),[60000]);
  authorized=false;
  const [rejected]=await once(second,'close');assert.equal(rejected,1008);
  const refused=await history();
  assert.equal(refused.statusCode,404);
  refused.resume();
});
