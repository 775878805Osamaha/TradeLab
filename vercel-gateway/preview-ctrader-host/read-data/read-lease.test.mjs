import {test} from 'node:test';
import assert from 'node:assert/strict';
import {randomBytes} from 'node:crypto';
import {createReadLeaseVault,createRedisVaultStore,requestRefresh} from './read-lease.mjs';
import {createDemoMarketReader} from './read-market.mjs';
function harness({attest,rotate}={}){
 let at=1_000_000,calls=0;const db=new Map(),key=randomBytes(32);
 const opts={key,now:()=>at,
  store:{read:async id=>db.get(id)??null,compareAndSet:async(id,e,n)=>{if((db.get(id)??null)!==e)return false;db.set(id,n);return true;}},
  attest:attest??(async()=>({permissionScope:0,accounts:[{accountId:'7',isLive:false}]})),
  refresh:async r=>{calls++;assert.equal(r,'old-refresh');return rotate?await rotate():{access:'new-access',refresh:'new-refresh',until:at+120000};}};
 const vault=createReadLeaseVault(opts);
 return {vault,db,opts,readCalls:()=>calls,advance:n=>at+=n,
 admit:()=>vault.admit({accountId:'7',grant:{access:'old-access',refresh:'old-refresh',until:at+120000}})};
}
test('sealed server lease survives new instance and concurrent refresh exchanges once',async()=>{
 const f=harness(),{sessionId}=await f.admit();const encrypted=f.db.get(sessionId);
 assert.doesNotMatch(encrypted,/old-access|old-refresh/);
 const second=createReadLeaseVault(f.opts);const op=async a=>a.access;
 assert.equal(await second.use(sessionId,op),'old-access');f.advance(65000);
 const race=await Promise.allSettled([second.use(sessionId,op),f.vault.use(sessionId,op)]);
 assert.equal(f.readCalls(),1);assert.ok(race.some(r=>r.value==='new-access'));
 assert.equal(await second.use(sessionId,op),'new-access');
});
test('failed refresh is terminal, crossed records are rejected',async()=>{
 const f=harness({rotate:async()=>{throw Error('transport');}}),a=await f.admit(),b=await f.admit();
 const copy=f.db.get(b.sessionId);f.db.set(b.sessionId,f.db.get(a.sessionId));
 await assert.rejects(()=>f.vault.use(b.sessionId,()=>{}),/vault_corrupt/);
 f.db.set(b.sessionId,copy);f.advance(65000);
 for(let i=0;i<2;i++)await assert.rejects(()=>f.vault.use(b.sessionId,()=>{}),/reauthorization_required/);
 assert.equal(f.readCalls(),1);
});
test('explicit view scope and exactly authorized demo account required before issuing lease',async()=>{
 for(const [permissionScope,accountId,isLive] of [[1,'7',false],[undefined,'7',false],[0,'8',false],[0,'7',true]]){
  const f=harness({attest:async()=>({permissionScope,accounts:[{accountId,isLive}]})});
  await assert.rejects(f.admit,/view_only/);assert.equal(f.db.size,0);
 }
});
test('scope reattestation rejects a fresh token with trade authority',async()=>{
 const f=harness({attest:async token=>({permissionScope:token==='old-access'?0:1,accounts:[{accountId:'7',isLive:false}]})});
 const {sessionId}=await f.admit();f.advance(65000);
 await assert.rejects(()=>f.vault.use(sessionId,()=>assert.fail('read permitted')),/reauthorization_required/);
});
test('refresh uses exact provider, never follows redirects or exposes upstream error text',async()=>{
 await assert.rejects(()=>requestRefresh({clientId:'fixture',clientSecret:'local-fake-secret',refresh:'local-fake-refresh',
 fetcher:async(url,opt)=>{assert.equal(url.origin,'https://openapi.ctrader.com');assert.equal(opt.redirect,'error');
 assert.equal(url.searchParams.get('grant_type'),'refresh_token');throw Error('must-not-echo');}}),{message:'refresh_failed'});
});
test('bounded UTC history deduplicates equal bars, exposes gaps, and rejects conflicts',async()=>{
 const base={open:10,high:11,low:9,close:10,volume:1};
 let rows=[{...base,timestamp:180000},{...base,timestamp:180000},{...base,timestamp:360000}];
 const market=createDemoMarketReader({vault:{use:(_s,fn)=>fn({access:'fixture',accountId:'7'})},
 now:()=>600000,demoChannel:{history:async()=>({hasMore:false,candles:rows})}});
 const range={symbol:4,period:'M1',from:60000,to:450000};
 const p=await market.historyPage('test',range);
 assert.equal(p.candles.length,2);assert.equal(p.nextTo,179999);
 assert.deepEqual(p.uncertainGaps,[{after:180000,before:360000}]);
 rows=[...rows,{...base,timestamp:180000,volume:12}];
 await assert.rejects(()=>market.historyPage('test',range),/conflicting/);
 rows=[];assert.equal((await market.historyPage('test',range)).status,'broker_empty_unverified');
});

test('approved exchange calls only demo, encrypts token pair, and exposes only bounded market metadata',async()=>{
 const {createReadOnlyCTraderData}=await import('./broker-data.mjs');
 const storeMap=new Map(),store={read:async k=>storeMap.get(k)??null,
   compareAndSet:async(k,expected,next)=>{if((storeMap.get(k)??null)!==expected)return false;storeMap.set(k,next);return true;}};
 const x=createReadOnlyCTraderData({vaultKey:randomBytes(32),store,clientId:'46509_demo_fixture',
   clientSecret:'fixture',demoOnlyGateway:{channel:isLive=>{
     assert.equal(isLive,false);
     return {request:async(op)=>{assert.equal(op,2149);return {permissionScope:'SCOPE_VIEW',ctidTraderAccount:[{ctidTraderAccountId:7,isLive:false}]};},
       symbols:async()=>[{symbolId:123,symbolName:'FIXTURE_ONLY'}]};
   }},fetcher:async(url)=>{assert.equal(url.hostname,'openapi.ctrader.com');return {
     ok:true,json:async()=>({accessToken:'fixture-access',refreshToken:'fixture-refresh',expiresIn:3600})};}});
 const callback='https://tradelab-ctrader-preview-ro.vercel.app/auth/ctrader/preview34/callback';
 await assert.rejects(()=>x.exchangeAdmittedCode({code:'fixture',redirectUri:callback,scope:'trading',accountId:'7'}),/code_rejected/);
 const lease=await x.exchangeAdmittedCode({code:'fixture',redirectUri:callback,scope:'accounts',accountId:'7'});
 assert.deepEqual(Object.keys(lease).sort(),['expires','sessionId']);
 assert.doesNotMatch(JSON.stringify([...storeMap.values()]),/fixture-refresh|fixture-access/);
 assert.deepEqual(await x.symbols(lease.sessionId),[{id:123,name:'FIXTURE_ONLY'}]);
});

test('aborted vault eligibility GET stops transport and refuses even a late successful body',async()=>{
 const abort=new AbortController();let transported;
 const f=harness(),{sessionId}=await f.admit();
 const store=createRedisVaultStore({partition:'legacy',origin:'https://offline-test.upstash.io',token:'offline-test-redis-token',
   fetcher:async (_origin,options)=>{
     transported=options.signal;
     return {ok:true,json:async()=>{abort.abort();return {result:f.db.get(sessionId)};}};
   }});
 const vault=createReadLeaseVault({...f.opts,store});
 await assert.rejects(vault.active(sessionId,abort.signal),{name:'AbortError'});
 assert.equal(transported.aborted,true);
 let lateReads=0;
 const noFetch=createReadLeaseVault({...f.opts,store:{...store,read(){lateReads++;}}});
 await assert.rejects(noFetch.active(sessionId,abort.signal),{name:'AbortError'});
 assert.equal(lateReads,0);
});

test('an abandoned read never starts broker refresh after the lease GET',async()=>{
 const f=harness(),{sessionId}=await f.admit(),abort=new AbortController();
 f.advance(65000);
 let reads=0,dispatches=0;
 const vault=createReadLeaseVault({...f.opts,store:{...f.opts.store,async read(id){
   reads++;abort.abort();return f.db.get(id);
 }}});
 await assert.rejects(vault.use(sessionId,()=>{dispatches++;},abort.signal),{name:'AbortError'});
 assert.equal(reads,1);
 assert.equal(f.readCalls(),0);
 assert.equal(dispatches,0);
 assert.equal(await f.vault.use(sessionId,x=>x.access),'new-access');
});

test('in-progress rotation finishes safely when its initiating reader leaves',async()=>{
 const abort=new AbortController();
 let begin,reply,dispatches=0;
 const started=new Promise(r=>{begin=r;});
 const f=harness({rotate:()=>{begin();return new Promise(r=>{reply=r;});}});
 const {sessionId}=await f.admit();f.advance(65000);
 const running=f.vault.use(sessionId,()=>{dispatches++;},abort.signal);
 await started;abort.abort();
 reply({access:'new-access',refresh:'new-refresh',until:1240000});
 await assert.rejects(running,{name:'AbortError'});
 assert.equal(dispatches,0);
 assert.equal(f.readCalls(),1);
 assert.equal(await f.vault.use(sessionId,x=>x.access),'new-access');
 assert.equal(f.readCalls(),1);
});

test('broker reader rejects off-slot fixed candles before inferring a verified page',async()=>{
 let timestamp=660000;
 const market=createDemoMarketReader({vault:{use:(_s,fn)=>fn({access:'fixture',accountId:'7'})},
  now:()=>1800000,demoChannel:{history:async()=>({hasMore:false,
    candles:[{timestamp,open:10,high:11,low:9,close:10,volume:1}]})}});
 const range={symbol:4,period:'M10',from:600000,to:1200000};
 await assert.rejects(()=>market.historyPage('fixture',range),/invalid_broker_candle/);
 timestamp=600000;
 const verified=await market.historyPage('fixture',range);
 assert.equal(verified.candles[0].timestamp,timestamp);
 assert.equal(verified.status,'range_lower_edge_reached');
});

test('private reuse inspection never rotates or exports an existing grant',async()=>{
 const f=harness(),{sessionId:id}=await f.admit(),blob=f.db.get(id);
 assert.equal(await f.vault.inspectExisting(id,'8'),'unknown');
 assert.equal(await f.vault.inspectExisting(id,'7'),'access_attested_refresh_unverified');
 f.advance(120001);
 assert.equal(await f.vault.inspectExisting(id,'7'),'expired_refresh_unverified');
 assert.equal(f.readCalls(),0);
 assert.equal(f.db.get(id),blob);
});
test('inspection discards a stale result on concurrent retirement',async()=>{
 const f=harness(),{sessionId:id}=await f.admit();
 const inspector=createReadLeaseVault({...f.opts,attest:async access=>{
   await f.vault.revoke(id);return f.opts.attest(access);
 }});
 assert.equal(await inspector.inspectExisting(id,'7'),'unknown');
});
test('new authorization requires separate atomic approval even after proof',async()=>{
 const {guardNewAuthorization}=await import('../vercel/owner-self-service-candidate.mjs');
 let count=0,available=true;
 const flow={issueFromPasskey:async()=>++count};
 for(const value of ['unknown','pending','missing','expired_refresh_unverified',true,null]){
   assert.equal(await guardNewAuthorization(flow,'fixture',async()=>value).issueFromPasskey({}),null);
 }
 const guarded=guardNewAuthorization(flow,'fixture',async()=>{
   if(!available)return null;
   available=false;return 'approved_new_once';
 });
 await Promise.all([guarded.issueFromPasskey({}),guarded.issueFromPasskey({})]);
 assert.equal(count,1);
});

test('Preview B sends one conditional SET per write, rejects ambiguous replies and never falls back',async()=>{
 const id='A'.repeat(43),path='tl-preview:ep39-b:demo-view-vault:'+id,calls=[];
 let reply={result:'OK'};
 const store=createRedisVaultStore({partition:'ep39-preview-b',origin:'https://fixture.upstash.io',
   token:'fixture-restricted-only',now:()=>1000,fetcher:async(_,opts)=>{
     calls.push(JSON.parse(opts.body));return Response.json(reply);
   }});
 assert.equal(await store.compareAndSet(id,null,'blob',4000),true);
 assert.equal(await store.compareAndSet(id,'blob','new',3000),true);
 assert.deepEqual(calls,[['SET',path,'blob','NX','PX','3000'],['SET',path,'new','IFEQ','blob','PX','2000']]);
 reply={result:null};
 assert.equal(await store.compareAndSet(id,'stale','new',3000),false);
 for(reply of [{result:1},{result:'OK',error:null},{error:'syntax error'}])
   await assert.rejects(store.compareAndSet(id,'blob','new',3000),/vault_store_unavailable/);
 assert.equal(calls.length,6);
 assert.ok(calls.every(x=>x[0]==='SET'&&x[1]===path));
});

test('an extra Demo account or duplicate changes the approved inventory and blocks reuse',async()=>{
 for(const extra of ['7','8']){
  let broader=false;
  const f=harness({attest:async()=>({permissionScope:'SCOPE_VIEW',
    accounts:[{accountId:'7',isLive:false},...(broader?[{accountId:extra,isLive:false}]:[])]})});
  const {sessionId}=await f.admit();
  broader=true;
  assert.equal(await f.vault.inspectExisting(sessionId,'7'),'unknown');
  await assert.rejects(f.admit,/view_only/);
  assert.equal(f.readCalls(),0);
 }
});

test('recovery discovery and reads stop before refresh, leaving both owner tokens untouched',async()=>{
 const f=harness(),{sessionId}=await f.admit(),prior=f.db.get(sessionId);
 const inspect=()=>createReadLeaseVault({...f.opts,existingAccessOnly:true});
 const limit=await inspect().verifiedAccessUntil(sessionId,'7');
 assert.equal(limit,1_060_000);
 await assert.rejects(inspect().admit({accountId:'7',grant:{}}),/existing_access_only/);
 f.advance(59999);
 assert.equal(await inspect().use(sessionId,g=>g.accountId),'7');
 f.advance(1);
 for(const delta of [0,11000,50000]){
   f.advance(delta);
   assert.equal(await inspect().verifiedAccessUntil(sessionId,'7'),null);
   await assert.rejects(inspect().active(sessionId),/existing_access_only/);
   const race=await Promise.allSettled([inspect(),inspect()].map(v=>v.use(sessionId,()=>assert.fail())));
   assert.ok(race.every(r=>r.status==='rejected'&&r.reason.message==='existing_access_only'));
   assert.ok(f.db.get(sessionId)===prior);assert.equal(f.readCalls(),0);
 }
 assert.throws(()=>createReadLeaseVault({...f.opts,existingAccessOnly:'true'}),/vault_config/);
});

test('resume-only broker rejects code exchange and market-triggered refresh before transport',async()=>{
 const {createReadOnlyCTraderData}=await import('./broker-data.mjs');
 const f=harness(),{sessionId}=await f.admit(),prior=f.db.get(sessionId);
 let sends=0,catalogs=0;
 const data=createReadOnlyCTraderData({existingAccessOnly:true,vaultKey:f.opts.key,
   store:f.opts.store,now:f.opts.now,clientId:'46509_local',clientSecret:'fixture',
   fetcher:async()=>{sends++;throw Error('forbidden');},
   demoOnlyGateway:{channel(live){
     assert.equal(live,false);
     return {symbols:async()=>{catalogs++;return [{symbolId:7,symbolName:'fixture'}];}};
   }}});
 await assert.rejects(data.exchangeAdmittedCode({code:'offline',accountId:'7',scope:'accounts',
   redirectUri:'https://tradelab-ctrader-preview-ro.vercel.app/auth/ctrader/preview34/callback'}),/existing_access_only/);
 assert.equal((await data.symbols(sessionId)).length,1);
 f.advance(60000);
 await assert.rejects(data.symbols(sessionId),/existing_access_only/);
 assert.deepEqual([sends,catalogs],[0,1]);assert.ok(f.db.get(sessionId)===prior);
});
