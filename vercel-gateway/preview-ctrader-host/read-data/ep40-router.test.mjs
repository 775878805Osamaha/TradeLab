import {test} from 'node:test';
import assert from 'node:assert/strict';
import {once} from 'node:events';
import {randomBytes,createHash} from 'node:crypto';
import {WebSocket} from 'ws';
import {ep40Device} from './ep40-device.mjs';
import {createEp40Router} from './ep40-router.mjs';
import {createReadLeaseVault} from './read-lease.mjs';
import {identityPrefix} from '../../scripts/private-registration/identity-stages.mjs';

const host='tradelab-ctrader-preview-ro.vercel.app';
const origin='https://'+host;
const opaque=()=>randomBytes(32).toString('base64url');
const hash=s=>createHash('sha256').update(s).digest('base64url');
const ticketPrefix=identityPrefix+'ep40:ticket:';
const account=42,symbol=7;
const request=(path,credential,body)=>new Request(origin+path,{
  method:body?'POST':'GET',body:body?JSON.stringify(body):undefined,
  headers:{...(body?{'content-type':'application/json'}:{}),...(credential?{authorization:'Bearer '+credential}:{})}});

// No provider, private operator, Android device or cloud service is contacted.
// Only the test guards below assert synthetic owner and installation evidence.
async function fixture(){
  let clock=Date.now();
  const now=()=>clock;
  const records=new Map(),vaultKey=randomBytes(32),keyId=opaque(),verifier=opaque();
  const vaultRows=new Map();
  const store={read:async id=>vaultRows.get(id)??null};
  const vault=createReadLeaseVault({key:vaultKey,now,
    store:{...store,compareAndSet:async(id,_expected,row)=>{vaultRows.set(id,row);return true;}},
    attest:async()=>({permissionScope:0,accounts:[{accountId:String(account),isLive:false}]})});
  const {sessionId:lease}=await vault.admit({accountId:String(account),
    grant:{access:'synthetic',refresh:'synthetic-unused',until:now()+3600000}});
  const pin={installation:keyId,owner:'synthetic-owner',account,lease,authorizationEpoch:opaque(),
    release:'b'.repeat(40),demo:true,permission:'SCOPE_VIEW',expires:now()+3600000,passkeyUV:true,
    ownerVerified:true,passkeyActive:true,demoVerified:true,inventoryVerified:true};
  async function identityCommand([op,k,value,mod,arg,last]){
    assert.ok(k.startsWith(identityPrefix+'ep40:'));
    if(op==='GET')return records.get(k)??null;
    assert.equal(op,'SET');
    if(mod==='NX'){
      assert.equal(arg,'PX');
      assert.ok(+last>0);
      if(k.startsWith(ticketPrefix))assert.ok(+last<=45000);
      if(records.has(k))return null;
    }else{
      assert.equal(mod,'IFEQ');assert.equal(last,'KEEPTTL');
      if(records.get(k)!==arg)return null;
    }
    records.set(k,value);
    return 'OK';
  }
  const device=ep40Device({command:identityCommand,macKey:randomBytes(32),now,
    verifyDevice:async()=>keyId,admission:{
      approved:async pair=>({...pin,appChallenge:pair.appChallenge,pairDigest:pair.pairDigest}),
      current:async()=>({...pin})}});
  const demoChannel={mode:'demo',scope:'SCOPE_VIEW',
    async request(type){
      assert.equal(type,2149);
      return {permissionScope:this.scope,ctidTraderAccount:[{ctidTraderAccountId:account,isLive:false}]};
    },
    async ep40DemoTrader(){return {balance:12345,moneyDigits:2,depositAssetId:2};},
    async symbols(){return [{symbolId:symbol,symbolName:'DEMO',ignored:'private'}];},
    async symbolDetails(){return {symbolId:symbol,digits:5};},
    async history(){
      return {hasMore:false,candles:[{timestamp:60000,open:3,high:4,low:2,close:3.5,volume:7}]};
    },
    async subscribeWithLifecycle(id,_access,selected,receive){
      queueMicrotask(()=>receive({timestamp:now(),ctidTraderAccountId:id,symbolId:selected,bid:110000,ask:110001}));
      return ()=>{};
    }};
  const config={enabled:true,device,identityCommand,store,vaultKey,demoChannel,now};
  const router=createEp40Router(config);
  async function step(action,payload){
    const response=await router.http(request('/auth/ctrader/ep40/'+action,null,payload));
    assert.equal(response.status,200);
    return response.json();
  }
  async function prove(operation,reference){
    const body={operation,appChallenge:hash(verifier),...(reference?{reference}:{})};
    const {challenge}=await step('challenge',body);
    return step('proof',{...body,challenge,proof:{chain:[],signature:'fixture',keyId}});
  }
  const {handle}=await prove('pair');
  const {sessionToken,reference}=await step('exchange',{handle,verifier});
  const issue=(body={account,symbol},credential=sessionToken)=>
    router.http(request('/v1/owner-read/ticket',credential,body));
  const history=(ticket,server=router,selected=symbol)=>server.http(request(
    '/v1/owner-read/history?symbol='+selected+'&period=M1&from=60000&to=120000',ticket));
  return {router,config,records,pin,vaultRows,prove,sessionToken,reference,
    issue,history,advance:ms=>{clock+=ms;}};
}

test('read access alone never enables registration or OAuth',async()=>{
  const off=createEp40Router();
  assert.equal((await off.http(request('/auth/ctrader/ep40/challenge',null,{}))).status,404);
  assert.equal(off.server.listening,false);
  const {router,config,sessionToken}=await fixture();
  assert.equal(router.server.listening,false);
  const enroll=new Request(origin+'/auth/ctrader/ep40/enroll',{headers:{cookie:'fixture=1',
    'sec-fetch-dest':'document','sec-fetch-mode':'navigate','sec-fetch-site':'none'}});
  assert.equal((await router.http(enroll)).status,404);
  assert.throws(()=>createEp40Router({...config,enrollment:{enabled:true}}));
  assert.throws(()=>createEp40Router({...config,demoChannel:{...config.demoChannel,mode:'live'}}));
  for(const path of ['/auth/ctrader/ep40/registration','/auth/ctrader/preview34/callback',
    '/v1/owner-read/symbols?account=42','/v1/owner-read/balance?account=42','/v1/owner-read/session'])
    assert.equal((await router.http(request(path,sessionToken))).status,404);
});

test('paired demo reads selected fields only and an encrypted ticket survives a cold router',async()=>{
  const {router,config,records,sessionToken,issue,history,pin}=await fixture();
  const get=async route=>(await router.http(request('/v1/owner-read/'+route,sessionToken))).json();
  assert.deepEqual(await get('symbols'),{symbols:[{id:symbol,name:'DEMO'}]});
  assert.equal((await get('balance')).balance,'123.45');
  const {ticket}=await (await issue()).json();
  const raw=records.get(ticketPrefix+hash(ticket));
  assert.equal(typeof raw,'string');
  for(const s of [pin.owner,pin.lease,pin.installation,ticket,sessionToken,hash(sessionToken)])
    assert.ok(!raw.includes(s));
  const response=await history(ticket,createEp40Router(config));
  assert.equal(response.status,200);
  assert.deepEqual((await response.json()).candles,[{timestamp:60000,open:3,high:4,low:2,close:3.5,volume:7}]);
  assert.equal((await history(ticket,router,8)).status,404);
  assert.equal((await router.http(request('/v1/owner-read/balance',ticket))).status,404);
});

test('wrong account, symbol, trade scope and mid-read revocation fail closed',async()=>{
  const {config,issue,history,pin}=await fixture();
  assert.equal((await issue({account:43,symbol})).status,404);
  assert.equal((await issue({account,symbol:8})).status,404);
  config.demoChannel.scope='SCOPE_TRADE';
  assert.equal((await issue()).status,404);
  config.demoChannel.scope=0;
  const {ticket}=await (await issue()).json();
  const historyPage=config.demoChannel.history;
  config.demoChannel.history=async()=>{pin.passkeyActive=false;return historyPage();};
  assert.equal((await history(ticket)).status,404);
});

test('reject expired, altered and copied tickets, plus changed encrypted lease',async()=>{
  const {records,issue,history,advance,vaultRows,pin}=await fixture();
  const {ticket}=await (await issue()).json();
  const key=ticketPrefix+hash(ticket),raw=records.get(key);
  const copy=opaque();
  records.set(ticketPrefix+hash(copy),raw);
  assert.equal((await history(copy)).status,404);
  records.set(key,(raw.startsWith('A')?'B':'A')+raw.slice(1));
  assert.equal((await history(ticket)).status,404);
  records.set(key,raw);
  advance(45001);
  assert.equal((await history(ticket)).status,404);
  const fresh=await (await issue()).json();
  vaultRows.set(pin.lease,vaultRows.get(pin.lease)+'x');
  assert.equal((await history(fresh.ticket)).status,404);
});

test('resume rotates bearer and invalidates prior tickets; signed disconnect retires replacement',async()=>{
  const {issue,history,prove,reference}=await fixture();
  const {ticket}=await (await issue()).json();
  const next=await prove('resume',reference);
  assert.equal((await issue()).status,404);
  assert.equal((await history(ticket)).status,404);
  const fresh=await (await issue({account,symbol},next.sessionToken)).json();
  assert.equal((await history(fresh.ticket)).status,200);
  await prove('disconnect',next.reference);
  assert.equal((await history(fresh.ticket)).status,404);
});

test('loopback WebSocket receives normalized synthetic quote then loses access after disconnect',
  {timeout:8000},async t=>{
    const {router,issue,history,prove,reference}=await fixture();
    const {ticket}=await (await issue()).json();
    const server=router.server;
    server.listen(0,'127.0.0.1');
    await once(server,'listening');
    const ws=new WebSocket('ws://127.0.0.1:'+server.address().port+'/v1/owner-read/quotes?symbol=7',
      {headers:{Host:host,Authorization:'Bearer '+ticket}});
    t.after(()=>{ws.terminate();server.closeAllConnections();server.close();});
    const [frame]=await once(ws,'message');
    const data=JSON.parse(frame);
    assert.deepEqual([data.type,data.symbol,data.bid,data.ask],['quote',7,1.1,1.10001]);
    const closing=once(ws,'close');
    assert.equal((await history(ticket)).status,404);
    await prove('disconnect',reference);
    assert.equal((await closing)[0],1008);
  });

test('one ticket admits one history request across competing cold routers without consuming on wrong symbol',async()=>{
  const {router,config,history,issue}=await fixture();
  let reads=0;
  const original=config.demoChannel.history;
  config.demoChannel.history=async(...args)=>{reads++;return original(...args);};
  const {ticket}=await (await issue()).json();
  assert.equal((await history(ticket,router,8)).status,404);
  const others=Array.from({length:6},()=>createEp40Router(config));
  const results=await Promise.all(others.map(cold=>history(ticket,cold)));
  assert.equal(results.filter(r=>r.status===200).length,1);
  assert.equal(results.filter(r=>r.status===404).length,5);
  assert.equal((await history(ticket)).status,404);
  assert.equal(reads,1);
  const next=await (await issue()).json();
  assert.equal((await history(next.ticket)).status,200);
  assert.equal(reads,2);
});

test('a dropped claim acknowledgement cannot grant a replay or reach the provider',async()=>{
  const {config,history,issue}=await fixture();
  const {ticket}=await (await issue()).json();
  let reads=0,claims=0;
  config.demoChannel.history=async()=>{reads++;throw Error('unexpected_provider_read');};
  const cold=createEp40Router({...config,async identityCommand(args,signal){
    const status=await config.identityCommand(args,signal);
    if(args[0]==='SET'&&args[1]===ticketPrefix+hash(ticket)){
      claims++;
      throw Error('synthetic_ack_lost');
    }
    return status;
  }});
  assert.equal((await history(ticket,cold)).status,404);
  assert.equal((await history(ticket)).status,404);
  assert.equal(claims,1);
  assert.equal(reads,0);
});

test('all mobile UTC periods use provider enums, closed bars, exact next cursor and gap witnesses',async()=>{
  const {router,config,issue}=await fixture();
  const times={M1:1,M2:2,M3:3,M4:4,M5:5,M10:10,M15:15,M30:30,H1:60,H4:240,H12:720};
  let providerCode=0;
  for(const [period,minutes] of Object.entries(times)){
    const width=minutes*60000;
    const to=(Math.floor(config.now()/width)-1)*width,from=to-Math.min(89*86400000,511*width);
    providerCode++;
    const timestamps=[to-width*2,to];
    const candles=timestamps.map(timestamp=>({timestamp,open:3,high:4,low:2,close:3.5,volume:9}));
    config.demoChannel.history=async(id,_access,selected,code,start,end,count,opts)=>{
      assert.deepEqual([id,selected,code,start,end,count,opts.older],[account,symbol,providerCode,from,to,128,true]);
      return {hasMore:true,candles};
    };
    const {ticket}=await (await issue()).json();
    const reply=await router.http(request('/v1/owner-read/history?symbol='+symbol+'&period='+period+
      '&from='+from+'&to='+to,ticket));
    assert.equal(reply.status,200,period);
    assert.deepEqual(await reply.json(),{candles,status:'continue',nextTo:timestamps[0]-1,
      uncertainGaps:[{after:timestamps[0],before:to}]});
  }
});
