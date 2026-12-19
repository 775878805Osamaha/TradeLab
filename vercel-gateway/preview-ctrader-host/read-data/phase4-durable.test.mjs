import test from 'node:test';
import assert from 'node:assert/strict';
import {spawnSync} from 'node:child_process';
import {mkdtempSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {openHistoryJournal} from './history-journal.mjs';
const scope={owner:'fixture-owner',account:7,symbol:10,period:'M1'};
const lease='H'.repeat(43);
const candle=t=>({timestamp:t,open:10,high:11,low:9,close:10,volume:1});
const page=times=>({candles:times.map(candle),nextTo:null,uncertainGaps:[],status:'range_lower_edge_reached'});
test('another process can revoke between preflight and commit; zero rows or cursor changes',()=>{
 const d=mkdtempSync(join(tmpdir(),'tl-fence-')),f=join(d,'live.db'),db=openHistoryJournal(f);
 try{
   db.start(scope,60000,120000);
   db.bindLease({lease,owner:scope.owner,account:7,expires:Date.now()+100000});
   db.assertLease(scope,lease); // prior final read now becomes stale
   const url=new URL('./history-journal.mjs',import.meta.url).href;
   const w=spawnSync(process.execPath,['--input-type=module','-e',
    `import {openHistoryJournal} from ${JSON.stringify(url)}; const db=openHistoryJournal(process.argv[1]); if(!db.revokeLease(${JSON.stringify(scope)},process.argv[2])) process.exit(2); db.close();`,f,lease],{encoding:'utf8'});
   assert.equal(w.status,0,w.stderr);
   assert.throws(()=>db.commit(scope,120000,page([60000,120000]),{lease}),/history_lease_revoked/);
   assert.equal(db.status(scope).cursor,120000);
   assert.deepEqual(db.rows(scope,{from:60000,to:120000}),[]);
   assert.throws(()=>db.bindLease({lease,owner:scope.owner,account:7,expires:Date.now()+100000}));
 }finally{db.close();rmSync(d,{recursive:true,force:true});}
});
test('disjoint windows do not download the bridge and defer an empty window for other work',()=>{
 const d=mkdtempSync(join(tmpdir(),'tl-backoff-')),f=join(d,'live.db');let time=Date.now();
 let db=openHistoryJournal(f,{now:()=>time});
 try{
   db.start(scope,60000,120000);db.start(scope,480000,600000);
   const r=db.commit(scope,600000,{...page([]),status:'broker_empty_truncated'});
   assert.equal(db.status(scope).cursor,120000);
   db.commit(scope,120000,page([60000,120000]));
   db.close();db=openHistoryJournal(f,{now:()=>time});
   assert.equal(db.status(scope).status,'retry_deferred');
   assert.equal(db.status(scope).retryAt,r.retryAt);
   time=r.retryAt;
   for(let i=2;i<=5;i++){const x=db.commit(scope,600000,{...page([]),status:'broker_empty_unverified'});time=x.retryAt;}
   assert.equal(db.status(scope).status,'needs_review');
   const overlap=db.start(scope,120000,480000);
   assert.equal(overlap.workStart,120001);assert.equal(overlap.workEnd,479999);
 }finally{db.close();rmSync(d,{recursive:true,force:true});}
});

test('bounded quote observation ignores market-closed stale tick and returns fresh four-digit pair only',async()=>{
 const {createDemoMarketReader}=await import('./read-market.mjs');
 const stamp=900000;let detached=0;
 const mk=p=>({ctidTraderAccountId:7,symbolId:10,...p});
 const market=createDemoMarketReader({vault:{use:(_lease,fn)=>fn({access:'fixture',accountId:'7'})},
   now:()=>stamp,demoChannel:{symbolDetails:async()=>({symbolId:'10',digits:4}),subscribe:async(_a,_b,_c,receive)=>{
     queueMicrotask(()=>{
       receive(mk({timestamp:stamp-10000,bid:110000,ask:110010}));
       receive(mk({timestamp:stamp,bid:123450}));
       receive(mk({timestamp:stamp,ask:123470}));
     });
     return ()=>{detached++;};
   }}});
 const q=await market.firstFreshQuote('fixture',10);
 assert.deepEqual(q,{provider:'ctrader',symbol:10,timestamp:stamp,bid:1.2345,ask:1.2347,spread:0.0002});
 await new Promise(resolve=>setImmediate(resolve));
 assert.equal(detached,1);
});

test('production history refuses Vercel scratch and unmounted or volatile paths',async()=>{
 const {validateMountedVolume,openVerifiedHistoryVolume}=await import('./durable-volume.mjs');
 const durable='31 29 8:1 / /mnt/history rw,noatime - ext4 /dev/data rw';
 assert.doesNotThrow(()=>validateMountedVolume('/mnt/history',durable));
 assert.throws(()=>validateMountedVolume('/tmp/history',durable),/persistent_mount/);
 assert.throws(()=>validateMountedVolume('/mnt/history',durable.replace('ext4','tmpfs')),/persistent_mount/);
 assert.throws(()=>validateMountedVolume('/mnt/history',durable.replace('rw,noatime','ro,noatime')),/persistent_mount/);
 assert.throws(()=>openVerifiedHistoryVolume('/mnt/history',{env:{VERCEL:'1'},expectedMarker:'a'.repeat(30)}),/persistent_mount/);
});

test('first quote is not published when the broker rejects the subscription after a pre-ack quote',async()=>{
 const {createDemoMarketReader}=await import('./read-market.mjs');
 const stamp=900000;
 const market=createDemoMarketReader({vault:{use:(_lease,fn)=>fn({access:'fixture',accountId:'7'})},
   now:()=>stamp,demoChannel:{symbolDetails:async()=>({symbolId:'10',digits:4}),
     async subscribe(_a,_b,_c,receive){
       receive({ctidTraderAccountId:7,symbolId:10,timestamp:stamp,bid:123450,ask:123470});
       throw Error('subscription_rejected');
     }}});
 await assert.rejects(market.firstFreshQuote('fixture',10),/spot_subscription_failed/);
});

test('first quote after a slow subscribe acknowledgment must still have both fresh sides',async()=>{
 const {createDemoMarketReader}=await import('./read-market.mjs');
 let stamp=900000,detached=0,acknowledge,deliver,started;
 const preAck=new Promise(r=>{started=r;});
 const market=createDemoMarketReader({vault:{use:(_lease,fn)=>fn({access:'fixture',accountId:'7'})},
   now:()=>stamp,demoChannel:{symbolDetails:async()=>({symbolId:'10',digits:4}),
     subscribe(_a,_b,_c,receive){
       deliver=p=>receive({ctidTraderAccountId:7,symbolId:10,...p});
       deliver({timestamp:stamp-1900,bid:123450});
       deliver({timestamp:stamp,ask:123470});
       const ack=new Promise(resolve=>{acknowledge=()=>resolve(()=>{detached++;});});
       started();return ack;
     }}});
 const quote=market.firstFreshQuote('fixture',10);
 await preAck;
 stamp+=101;acknowledge();
 await new Promise(r=>setImmediate(r));
 deliver({timestamp:stamp,bid:120000,ask:120010});
 assert.deepEqual(await quote,{provider:'ctrader',symbol:10,timestamp:900101,bid:1.2,ask:1.2001,spread:0.0001});
 assert.equal(detached,1);
});
