import test from 'node:test';
import assert from 'node:assert/strict';
import {once} from 'node:events';
import {get,request} from 'node:http';
import {composeOwnerForegroundRuntime,createOwnerForegroundRuntime} from './owner-foreground-runtime.mjs';
import {WebSocket} from 'ws';
import {createForegroundVercelServer} from './foreground-vercel.mjs';
const host='tradelab-ctrader-preview-ro.vercel.app';
const ticket='T'.repeat(43),lease='L'.repeat(43);
const headers={Host:host,Authorization:'Bearer '+ticket};
async function start(t,config){
  const s=typeof config.listen==='function'?config:createForegroundVercelServer(config);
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

test('ticket HTTP issuance authorizes an independent server while the owner lease remains active',async t=>{
  let revoked=false;
  const cells=new Map();
  const store={read:async k=>cells.get(k)??null,putOnce:async (k,v)=>{cells.set(k,v);return true;}};
  const market={details:async (_lease,symbol)=>({symbolId:symbol}),
    assertSessionActive:async()=>{if(revoked)throw Error('revoked');},
    stream:async (_lease,{deliver,signal})=>{
      await deliver({quote:{timestamp:120000,bid:10,ask:11,spread:1}});
      if(!signal.aborted)await once(signal,'abort');
    }};
  const expiry=Date.now()+60000;
  const config={enabled:true,market,store,
    verifyMobileBinding:async (credential,_signal,account)=>credential==='app.owner.signature'&&account===7
      ?{owner:'owner-demo',account,demo:true,scope:'SCOPE_VIEW',lease,expires:expiry}:null,
    findOwnerBinding:async (owner,account)=>!revoked&&owner==='owner-demo'&&account===7
      ?{owner,account,demo:true,scope:'SCOPE_VIEW',lease,expires:expiry}:null};
  const issuedAt=await start(t,createOwnerForegroundRuntime(config));
  function issue(account){
    const body=JSON.stringify({account,symbol:42});
    return new Promise((resolve,reject)=>{
      const req=request('http://'+issuedAt+'/v1/owner-read/ticket',{
        method:'POST',headers:{Host:host,Authorization:'Bearer app.owner.signature',
          'Content-Type':'application/json','Content-Length':Buffer.byteLength(body)}},resolve);
      req.once('error',reject);req.end(body);
    });
  }
  const unauthorized=await issue(8);assert.equal(unauthorized.statusCode,404);unauthorized.resume();
  const allowed=await issue(7);assert.equal(allowed.statusCode,200);
  const chunks=[];for await(const chunk of allowed)chunks.push(chunk);
  const cap=JSON.parse(Buffer.concat(chunks));
  assert.deepEqual(Object.keys(cap),['ticket','expiresUtcMs','symbol']);
  const readAt=await start(t,createOwnerForegroundRuntime(config));
  const url='ws://'+readAt+'/v1/owner-read/quotes?symbol=42';
  const socket=new WebSocket(url,{headers:{Host:host,Authorization:'Bearer '+cap.ticket}});
  const [raw]=await once(socket,'message');assert.equal(JSON.parse(raw).symbol,42);
  revoked=true;
  const [reason]=await once(socket,'close');assert.equal(reason,1008);
  const retired=new WebSocket(url,{headers:{Host:host,Authorization:'Bearer '+cap.ticket}});
  const [,reject]=await once(retired,'unexpected-response');assert.equal(reject.statusCode,404);reject.resume();
});

test('foreground ticket remains bound to the exact app session when the account is rebound',async()=>{
  const now=()=>100000,owner='owner-demo',account=7;
  const original={owner,account,lease,demo:true,scope:'SCOPE_VIEW',expires:160000};
  const replacement={...original,lease:'R'.repeat(43)};
  let bound=replacement,details=0,writes=0;
  const fixture=composeOwnerForegroundRuntime({enabled:true,now,
    verifyMobileBinding:async()=>original,
    findOwnerBinding:async()=>bound,
    store:{read:async()=>null,putOnce:async()=>{writes++;return true;}},
    market:{assertSessionActive:async()=>{},stream:async()=>{},
      details:async(_lease,symbol)=>{details++;return {symbolId:symbol};}}});
  const issue=()=>fixture.ticketRequest(new Request('https://'+host+'/v1/owner-read/ticket',{
    method:'POST',headers:{authorization:'Bearer app.owner.signature','content-type':'application/json'},
    body:JSON.stringify({account,symbol:42})}));
  assert.equal((await issue()).status,404);
  assert.equal(details,0);
  assert.equal(writes,0);
  bound=original;
  assert.equal((await issue()).status,200);
  assert.equal(details,1);
  assert.equal(writes,1);
});

test('an abandoned owner ticket does not dispatch symbol metadata or write a ticket',async()=>{
  const abort=new AbortController(),now=()=>100000,owner='owner-demo',account=7;
  const binding={owner,account,lease,demo:true,scope:'SCOPE_VIEW',expires:160000};
  let checks=0,details=0,writes=0,seenSignal;
  const runtime=composeOwnerForegroundRuntime({enabled:true,now,
    verifyMobileBinding:async()=>binding,findOwnerBinding:async()=>binding,
    store:{read:async()=>null,putOnce:async()=>{writes++;return true;}},
    market:{async assertSessionActive(_lease,signal){
      if(++checks===1){seenSignal=signal;abort.abort();}
    },stream:async()=>{},details:async(_lease,symbol)=>{
      details++;return {symbolId:symbol};
    }}});
  const request=()=>new Request('https://'+host+'/v1/owner-read/ticket',{
    method:'POST',signal:checks===0?abort.signal:undefined,
    headers:{authorization:'Bearer app.owner.signature','content-type':'application/json'},
    body:JSON.stringify({account,symbol:42})});
  assert.equal((await runtime.ticketRequest(request())).status,404);
  assert.equal(details,0);
  assert.equal(writes,0);
  assert.equal(seenSignal?.aborted,true);
  assert.equal((await runtime.ticketRequest(request())).status,200);
  assert.equal(details,1);
  assert.equal(writes,1);
});

test('Node foreground history enforces the same fixed-period slot contract',async t=>{
  let timestamp=660000;
  const endpoint=await start(t,{enabled:true,authorize:()=>({lease}),market:{
    assertSessionActive(){},stream(){assert.fail('history must not open a quote stream');},
    historyPage(){return {candles:[{timestamp,open:2,high:3,low:1,close:2,volume:8}],
      nextTo:null,status:'range_lower_edge_reached',uncertainGaps:[]};},
  }});
  const fetchHistory=()=>new Promise((resolve,reject)=>get('http://'+endpoint+
    '/v1/owner-read/history?symbol=7&period=M10&from=600000&to=1200000',{headers},resolve).once('error',reject));
  const rejected=await fetchHistory();
  assert.equal(rejected.statusCode,404);
  rejected.resume();
  timestamp=600000;
  const valid=await fetchHistory();
  assert.equal(valid.statusCode,200);
  const chunks=[];for await(const chunk of valid)chunks.push(chunk);
  assert.equal(JSON.parse(Buffer.concat(chunks)).candles[0].timestamp,timestamp);
});
