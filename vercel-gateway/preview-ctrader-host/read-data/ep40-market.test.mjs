import {test} from 'node:test';
import assert from 'node:assert/strict';
import {EventEmitter} from 'node:events';
import {CTraderGateway} from '../../ctrader.mjs';
import {createReadLeaseVault} from './read-lease.mjs';
import {createEp40BalanceReader,createEp40BalanceHttp} from './ep40-market.mjs';

const account=37;
const now=()=>1893456000000;
const address='https://tradelab-ctrader-preview-ro.vercel.app/v1/owner-read/balance';
const request=(suffix='',headers={})=>new Request(address+suffix,{headers:{authorization:'Bearer mobile.example.fake',...headers}});

function fixture(t,{scope='SCOPE_VIEW',accounts=[{ctidTraderAccountId:account,isLive:false}],
    trader={},outerId=account,enabled=true,onTrader=()=>{}}={}){
  const sent=[];
  const socket=new EventEmitter();
  socket.readyState=1;
  socket.close=()=>{socket.readyState=3;socket.emit('close');};
  t.after(socket.close);
  socket.send=(input,callback)=>{
    const {payloadType:type,clientMsgId,payload}=JSON.parse(input);
    sent.push(type);
    if(type===2121){
      assert.deepEqual(payload,{ctidTraderAccountId:account});
      onTrader();
    }
    const replies={
      2100:{},2149:{permissionScope:scope,ctidTraderAccount:accounts},
      2102:{ctidTraderAccountId:account},2121:{ctidTraderAccountId:outerId,trader:{
        ctidTraderAccountId:String(account),balance:'10053099944',moneyDigits:8,depositAssetId:'2',
        brokerName:'must_not_leave_server',...trader}}
    };
    assert.ok(Object.hasOwn(replies,type));
    callback();
    queueMicrotask(()=>socket.emit('message',Buffer.from(JSON.stringify({clientMsgId,
      payloadType:type+1,payload:replies[type]}))));
  };
  const gateway=new CTraderGateway('synthetic','synthetic',{ep40DemoBalance:enabled,socketFactory:url=>{
    assert.equal(url,'wss://demo.ctraderapi.com:5036');
    queueMicrotask(()=>socket.emit('open'));
    return socket;
  }});
  return {sent,demoChannel:gateway.channel(false),live:gateway.channel(true)};
}

async function bound(t,opts={}){
  let blob;
  const store={read:async()=>blob,compareAndSet:async(_id,_old,next)=>{blob=next;return true;}};
  const vaultKey=Buffer.alloc(32,8);
  const vault=createReadLeaseVault({key:vaultKey,store,now,
    attest:async()=>({permissionScope:0,accounts:[{accountId:String(account),isLive:false}]})});
  const {sessionId:lease}=await vault.admit({accountId:String(account),grant:{
    access:'synthetic',refresh:'never_used',until:now()+(opts.left??900000)}});
  const binding={lease,account,demo:true,scope:'SCOPE_VIEW',expires:now()+300000,owner:'owner'};
  const {demoChannel,sent}=fixture(t,{...opts,onTrader:()=>{if(opts.replace)blob+='x';}});
  const readBalance=createEp40BalanceReader({store:{read:store.read},vaultKey,demoChannel,now});
  const handle=createEp40BalanceHttp({authorize:async()=>binding,readBalance,now});
  return {readBalance,handle,binding,sent};
}

test('EP40 trader read is isolated from default, generic and live dispatch',async t=>{
  for(const enabled of [false,'true']){
    const {demoChannel,sent}=fixture(t,{enabled});
    await assert.rejects(demoChannel.ep40DemoTrader(account,'synthetic'),/denied/);
    assert.deepEqual(sent,[]);
  }
  const {demoChannel,live,sent}=fixture(t);
  await assert.rejects(live.ep40DemoTrader(account,'synthetic'),/denied/);
  await assert.rejects(demoChannel.send(2121,{ctidTraderAccountId:account}),/blocked/);
  await assert.rejects(demoChannel.send(2106,{}),/blocked/);
  for(const id of [0,-1,1.5,'37',Number.MAX_SAFE_INTEGER+1])
    await assert.rejects(demoChannel.ep40DemoTrader(id,'synthetic'),/denied/);
  assert.deepEqual(sent,[]);
});

test('encrypted read-only lease uses application, list, account and trader in order, no identity fields escape',async t=>{
  const {handle,sent}=await bound(t);
  const result=await handle(request());
  assert.equal(result.status,200);
  assert.equal(result.headers.get('cache-control'),'no-store');
  assert.deepEqual(await result.json(),{balance:'100.53099944',depositAssetId:2,
    asOfUtcMs:now(),demo:true,scope:'accounts'});
  assert.deepEqual(sent,[2100,2149,2102,2121]);
  await handle(request());
  assert.deepEqual(sent,[2100,2149,2102,2121,2149,2121]);
});

test('deny live, extra, wrong or implicitly scoped accounts before account authentication',async t=>{
  const row={ctidTraderAccountId:account,isLive:false};
  for(const opts of [{scope:null},{scope:1},{scope:'SCOPE_TRADE'},{accounts:[row,row]},
      {accounts:[{...row,isLive:true}]},{accounts:[{ctidTraderAccountId:account}]},
      {accounts:[{...row,ctidTraderAccountId:21}]}]){
    const {handle,sent}=await bound(t,opts);
    assert.equal((await handle(request())).status,404);
    assert.deepEqual(sent,[2100,2149]);
  }
});

test('int64 decimal is exact and incomplete or ambiguous provider values fail closed',async t=>{
  const {handle}=await bound(t,{scope:0,trader:{balance:'-9223372036854775808',moneyDigits:2}});
  assert.equal((await (await handle(request())).json()).balance,'-92233720368547758.08');
  for(const trader of [{ctidTraderAccountId:38},{balance:'9223372036854775808'},{balance:2.5},
      {balance:Number.MAX_SAFE_INTEGER+1},{moneyDigits:undefined},{moneyDigits:-1},
      {moneyDigits:19},{depositAssetId:'2e2'},{depositAssetId:0}]){
    const res=await (await bound(t,{trader})).handle(request());
    assert.equal(res.status,404);
    assert.equal(await res.text(),'');
  }
});

test('refuse stale lease, replacement, ownership change, client account selection or cancellation',async t=>{
  const stale=await bound(t,{left:45000});
  assert.equal((await stale.handle(request())).status,404);
  assert.deepEqual(stale.sent,[]);
  for(const opts of [{outerId:41},{replace:true}]){
    const {handle}=await bound(t,opts);
    assert.equal((await handle(request())).status,404);
  }
  const {binding,handle,readBalance,sent}=await bound(t);
  assert.equal((await handle(request('?account=37'))).status,404);
  assert.equal((await handle(request('',{cookie:'malformed'}))).status,404);
  await assert.rejects(readBalance({...binding,account:38}));
  await assert.rejects(readBalance(binding,AbortSignal.abort()));
  assert.deepEqual(sent,[]);
  let n=0;
  const changed=createEp40BalanceHttp({now,readBalance,authorize:async()=>n++?{...binding,owner:'new'}:binding});
  assert.equal((await changed(request())).status,404);
  assert.deepEqual(sent,[2100,2149,2102,2121]);
});
