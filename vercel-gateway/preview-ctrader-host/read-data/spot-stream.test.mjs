import test from 'node:test';
import assert from 'node:assert/strict';
import {runDemoSpotStream} from './spot-stream.mjs';
const tick=(timestamp,bid,ask)=>({ctidTraderAccountId:7,symbolId:4,timestamp,bid,ask});
const vault={use:(_key,fn)=>fn({accountId:'7',access:'fixture'})};
test('stream reconnect does not combine generations and marks unverified gap',async()=>{
 const ctl=new AbortController();let now=10000,opened=0,closed=0;const rows=[];let fence;
 const channel={symbolDetails:async()=>({symbolId:'4',digits:5}),
   async subscribeWithLifecycle(a,t,s,update,disconnect){
     opened++;const n=opened;fence=disconnect;
     queueMicrotask(()=>{
       if(n===1)update(tick(now,130000,130005));
       else{
         update(tick(now,undefined,129005)); // old generation bid must not be used
         update(tick(now,129000,undefined));
       }
     });
     return ()=>{closed++;};
   }};
 const result=await runDemoSpotStream({vault,channel,session:'fixture',symbol:4,signal:ctl.signal,
   now:()=>now,delay:async()=>{now+=3000;},assertOwner:async()=>{},deliver:async row=>{
     rows.push(row);if(rows.length===1)fence();else ctl.abort();
   }});
 assert.deepEqual(rows.map(r=>[r.quote.bid,r.quote.ask,r.gapUnverified]),[[1.3,1.30005,false],[1.29,1.29005,true]]);
 assert.equal(result.reconnects,1);assert.equal(closed,2);
});
test('revoked viewer gets no quote and subscription is detached',async()=>{
 const ctl=new AbortController();let check=0,detached=0;
 const channel={symbolDetails:async()=>({symbolId:4,digits:5}),async subscribeWithLifecycle(a,t,s,cb){
  queueMicrotask(()=>cb(tick(10000,130000,130005)));return ()=>{detached++;};
 }};
 await assert.rejects(runDemoSpotStream({vault,channel,session:'fixture',symbol:4,signal:ctl.signal,now:()=>10000,
  assertOwner:async()=>{if(++check>1)throw Error('revoked');},deliver:()=>assert.fail('unauthorized quote')}),/revoked/);
 assert.equal(detached,1);
});
test('abort during subscription detaches even a late successful listener',async()=>{
 const ctl=new AbortController();let release,startResolve,detached=0;
 const start=new Promise(r=>{startResolve=r;});
 const channel={symbolDetails:async()=>({symbolId:4,digits:5}),subscribeWithLifecycle:async()=>{
   startResolve();
   await new Promise(r=>{release=r;});return ()=>{detached++;};
 }};
 const running=runDemoSpotStream({vault,channel,session:'fixture',symbol:4,signal:ctl.signal,assertOwner:async()=>{},deliver:()=>assert.fail('aborted quote')});
 await start;ctl.abort();await running;release();await new Promise(r=>setImmediate(r));
 assert.equal(detached,1);
});

test('delivery rechecks the age of both quote sides after owner verification',async()=>{
 const ctl=new AbortController(),published=[];
 let now=10000,checks=0,send,detached=0;
 const channel={symbolDetails:async()=>({symbolId:4,digits:5}),async subscribeWithLifecycle(a,t,s,cb){
   send=cb;
   queueMicrotask(()=>{
     cb(tick(8100,130000,undefined));
     cb(tick(10000,undefined,130005));
   });
   return ()=>{detached++;};
 }};
 const out=await runDemoSpotStream({vault,channel,session:'fixture',symbol:4,signal:ctl.signal,
   now:()=>now,maxReconnects:0,idleMs:100,assertOwner:async()=>{
     if(++checks===2){
       now=10101; // Only the cached bid has expired.
       queueMicrotask(()=>send(tick(now,129000,129005)));
     }
   },deliver:row=>{published.push(row.quote);ctl.abort();}});
 assert.equal(detached,1);
 assert.equal(out.publicationCount,1);
 assert.deepEqual(published,[{provider:'ctrader',symbol:4,timestamp:10101,bid:1.29,ask:1.29005,spread:0.00005}]);
});
