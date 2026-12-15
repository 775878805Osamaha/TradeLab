import {test} from 'node:test';
import assert from 'node:assert/strict';
import {randomBytes} from 'node:crypto';
import {createPreviewCTraderHandler,prefix,packageName,returnPath} from './host.mjs';
import {createStrictBrokerPorts,redisClaimOnce} from './services.mjs';
import {createPreview34OAuth} from '../ctrader-preview-oauth.mjs';
import {hash} from '../session.mjs';

const config = {
  enabled:true,originVerified:true,signerVerified:true,providerVerified:true,
  origin:'https://ctrader-preview.fixture.com',
  productionOrigin:'https://gateway.fixture.com',clientId:'987',productionClientId:'456',
  signer:Array(32).fill('AA').join(':'),encryptionSalt:randomBytes(32).toString('base64'),
  brokerSecret:'only-a-fake-test-credential-not-live',
};
const verifier = 'A'.repeat(43);
const now = 1780000000000;
const account = Object.freeze({accountId:'7',isLive:false,broker:'fixture',login:null});
function fixture(extra={}) {
  const claims = new Set();
  const calls = [];
  const ports = {
    now:() => now,
    claimOnce:async (scope,nonce) => {
      const key=scope+nonce;
      if (claims.has(key)) return false;
      claims.add(key); return true;
    },
    exchange:async (row) => {calls.push(['exchange',row.scope]);return {access:'fixture',until:now+120000,scope:'accounts'};},
    accounts:async () => {calls.push(['accounts']);return [account];},
    symbols:async entry => {calls.push(['symbols',entry.accountId]);return [{symbolId:4,symbolName:'XAUUSD'}];},
    candles:async (entry,access,symbol,period,from,to,count,options) => {
      calls.push(['candles',entry.accountId,symbol,period,from,to,count,options]);
      return {
      candles:[{timestamp:60000,open:12,high:12,low:12,close:12,volume:1}],hasMore:false,
      ...(options.older ? {queryMode:'count_back'} : {}),
    };},
    ...extra,
  };
  return {handler:createPreviewCTraderHandler(config,ports),calls,ports};
}
async function request(handler,url,{method='GET',headers={},body=''}={}) {
  const req = {
    method,url,headers,
    async *[Symbol.asyncIterator]() { if(body) yield Buffer.from(body); },
  };
  const observed = {};
  const res = {
    headersSent:false,
    writeHead(code,returned) { observed.code=code; observed.headers=returned; this.headersSent=true; },
    end(output='') { observed.body=output; },
  };
  await handler(req,res);
  assert.equal(observed.headers['Cache-Control'],'no-store');
  assert.equal(observed.headers['Referrer-Policy'],'no-referrer');
  return observed;
}
async function flow(handler, expectedOrigin=config.origin) {
  const challenge = hash(verifier);
  const begin = await request(handler,prefix+'/start?challenge='+challenge,{headers:{host:'ignored.invalid'}});
  assert.equal(begin.code,302);
  const target = new URL(begin.headers.Location);
  assert.equal(target.origin,'https://id.ctrader.com');
  assert.equal(target.searchParams.get('scope'),'accounts');
  assert.equal(target.searchParams.get('redirect_uri'),expectedOrigin+prefix+'/callback');
  const [, cookie] = begin.headers['Set-Cookie'].match(/^(__Host-[^;]+);/u);
  assert.match(begin.headers['Set-Cookie'], /Path=\/; Secure; HttpOnly; SameSite=Lax$/u);
  return {params:'?state='+target.searchParams.get('state')+'&code=fixture',cookie};
}
async function redeem(handler,ticket) {
  return request(handler,prefix+'/redeem',{
    method:'POST',headers:{'content-type':'application/json'},
    body:JSON.stringify({ticket,verifier}),
  });
}
test('default host does not expose authorization, App Links, market reads or old production routes',async () => {
  const handler=createPreviewCTraderHandler({});
  const ready=await request(handler,prefix+'/readiness');
  assert.deepEqual(JSON.parse(ready.body),{protocol:'tradelab.preview34.ctrader.v1',enabled:false,scope:'accounts',readOnly:true});
  for (const p of [prefix+'/start','/.well-known/assetlinks.json','/v1/accounts','/healthz','/auth/ctrader/start'])
    assert.equal((await request(handler,p)).code,404);
  for (const key of ['originVerified','signerVerified','providerVerified'])
    assert.throws(()=>createPreviewCTraderHandler({...config,[key]:false}),/unverified/);
  assert.throws(()=>createPreviewCTraderHandler({...config,origin:'https://temp.vercel.app'}),/unverified/);
});
test('only the registered stable Vercel origin may pass the normal isolation gates', async () => {
  const origin = 'https://tradelab-ctrader-preview-ro.vercel.app';
  const registered = {...config,origin, registeredApplicationId:'46509',
    registeredCallback:origin+prefix+'/callback'};
  const {ports} = fixture();
  for (const change of [
    {registeredApplicationId:'46500'},
    {registeredCallback:registered.registeredCallback+'/'},
    {origin:'https://other.vercel.app'},
    {origin:origin+':443'},
    {originVerified:false}, {signerVerified:false}, {providerVerified:false},
  ]) {
    assert.throws(()=>createPreviewCTraderHandler({...registered,...change},ports),/unverified/);
  }
  assert.throws(()=>createPreviewCTraderHandler({...registered,clientId:config.productionClientId},ports),
    /invalid_preview_configuration/);
  const verified = createPreviewCTraderHandler(registered,ports);
  const ready = await request(verified,prefix+'/readiness');
  assert.equal(JSON.parse(ready.body).scope,'accounts');
  await flow(verified,origin);
});

test('end to end: pinned app link and audience, exact fields, one oauth use, only authorized market reads',async () => {
  const {handler,calls,ports}=fixture();
  const association=await request(handler,'/.well-known/assetlinks.json');
  assert.equal(JSON.parse(association.body)[0].target.package_name,packageName);
  assert.deepEqual(JSON.parse(association.body)[0].target.sha256_cert_fingerprints,[config.signer]);
  const {params,cookie}=await flow(handler);
  const req={headers:{cookie}};
  const repeats=await request(handler,prefix+'/callback'+params+'&state=duplicate',req);
  assert.equal(repeats.code,400);
  assert.match(repeats.headers['Set-Cookie'], /Max-Age=0/);
  const callbacks=await Promise.all([1,2].map(()=>request(handler,prefix+'/callback'+params,req)));
  assert.deepEqual(callbacks.map(r=>r.code).sort(),[302,400]);
  const link=new URL(callbacks.find(x=>x.code===302).headers.Location);
  assert.equal(link.origin,config.origin);
  assert.equal(link.pathname,returnPath);
  assert.equal(link.search,'');
  const ticket=new URLSearchParams(link.hash.slice(1)).get('ticket');
  const landing=await request(handler,returnPath);
  assert.equal(landing.code,200); assert.ok(!landing.body.includes(ticket));
  assert.equal((await request(handler,prefix+'/redeem',{method:'POST',
    headers:{'content-type':'application/json'},
    body:'{"ticket":"a","ticket":"b","verifier":"'+verifier+'"}',
  })).code,400);
  const redeems=await Promise.all([1,2].map(()=>redeem(handler,ticket)));
  assert.deepEqual(redeems.map(r=>r.code).sort(),[200,400]);
  const lease=JSON.parse(redeems.find(x=>x.code===200).body);
  assert.deepEqual(Object.keys(lease).sort(),['permission','sessionToken']);
  const legacy=createPreview34OAuth({...config,packageName:'com.tradelab.engineeringpreview34'},ports);
  assert.throws(()=>legacy.readOnlyLease(lease.sessionToken),/invalid_preview_credential/);
  const auth={headers:{authorization:'Bearer '+lease.sessionToken}};
  assert.equal((await request(handler,'/v1/symbols?accountId=8',auth)).code,403);
  assert.equal((await request(handler,'/v1/symbols?accountId=7&accountId=7',auth)).code,400);
  assert.equal((await request(handler,'/v1/symbols?accountId=7',auth)).code,200);
  const page=await request(handler,'/v1/candles?accountId=7&symbolId=4&period=M1&from=0&to=120000&count=4',auth);
  assert.equal(page.code,200);
  assert.equal(JSON.parse(page.body).accountId,'7');
  assert.equal(page.headers['x-tradelab-session'],undefined);
  for (const [period, code] of [['M2',2],['M4',4],['M10',6],['H12',11]]) {
    const r=await request(handler,`/v1/candles?accountId=7&symbolId=4&period=${period}&from=0&to=120000&count=4`,auth);
    assert.equal(r.code,200,period);
    assert.equal(JSON.parse(r.body).period,period);
    assert.equal(calls.findLast(call=>call[0]==='candles')[3],code);
  }

  const candlePath='/v1/candles?accountId=7&symbolId=4&period=M1&from=0&to=119999&count=128';
  const older=await request(handler,candlePath+'&page=older',auth);
  assert.equal(older.code,200);
  assert.equal(JSON.parse(older.body).queryMode,'count_back');
  assert.deepEqual(calls.findLast(call=>call[0]==='candles').slice(-2),[128,{older:true}]);
  for (const bad of [candlePath+'&page=something',candlePath+'&page=older&page=older',
                     candlePath.replace('count=128','count=129')+'&page=older'])
    assert.equal((await request(handler,bad,auth)).code,400);
  for (const route of ['/v1/ticks','/v1/order','/v1/spot','/v1/logout'])
    assert.equal((await request(handler,route,auth)).code,404);
  assert.deepEqual(calls.filter(r=>r[0]==='exchange'),[['exchange','accounts']]);
});
test('claim store failures are closed before broker exchange',async () => {
  const {handler,calls}=fixture({claimOnce:async ()=>{throw Error('must-not-leak');}});
  const {params,cookie}=await flow(handler);
  const r=await request(handler,prefix+'/callback'+params,{headers:{cookie}});
  assert.equal(r.code,400);
  assert.doesNotMatch(r.body,/must-not-leak/);
  assert.deepEqual(calls,[]);
});
test('atomic Redis accepts only canonical dedicated API and one NX grant',async () => {
  let payload;
  const keys = new Set();
  const claim = redisClaimOnce({origin:'https://fake-redis.upstash.io',token:'only-placeholder-token',now:()=>now,
    fetcher:async (url,options) => {
      assert.equal(url,'https://fake-redis.upstash.io');
      assert.equal(options.redirect,'error');
      payload=JSON.parse(options.body);
      if (keys.has(payload[1])) return {ok:true,json:async()=>({result:null})};
      keys.add(payload[1]);
      return {ok:true,json:async()=>({result:'OK'})};
    }});
  const attempts=await Promise.all([1,2].map(()=>claim('tradelab.integratedpreview.ctrader.flow',verifier,now+120000)));
  assert.deepEqual(attempts,[true,false]);
  assert.match(payload[1],/^tl-preview:[a-f0-9]{64}$/u);
  assert.deepEqual([payload[0],...payload.slice(2)],['SET','1','NX','PX','180000']);
  assert.equal(await claim('production.flow',verifier,now+120000),false);
  assert.equal(await claim('tradelab.integratedpreview.ctrader.flow',verifier,now-1),false);
  assert.throws(()=>redisClaimOnce({origin:'https://upstash.io.example.com',token:'only-placeholder-token'}));
});
test('only explicit Open API view attestation permits lease, original refresh never retained',async () => {
  for (const permissionScope of [undefined,'SCOPE_TRADE','SCOPE_VIEW',0]) {
    const calls=[];
    const upstream={channel:isLive=>({request:async (operation,args)=>{
      assert.equal(operation,2149);assert.deepEqual(args,{accessToken:'fake-access'});
      if(isLive)throw Error('test host with no connection');
      return {permissionScope,ctidTraderAccount:[{ctidTraderAccountId:'7',isLive:false}]};
    }})};
    const ports=createStrictBrokerPorts({upstream,clientId:'9',clientSecret:'only-test-placeholder',now:()=>now,
      fetcher:async (url,options)=>{
        assert.equal(url.origin,'https://openapi.ctrader.com'); assert.equal(options.redirect,'error');
        calls.push(1); return {ok:true,json:async()=>({accessToken:'fake-access',refreshToken:'never-used',expiresIn:3000})};
      }});
    const exchange=ports.exchange({code:'fake',redirectUri:config.origin+prefix+'/callback',scope:'accounts'});
    if(permissionScope==null || permissionScope==='SCOPE_TRADE') await assert.rejects(exchange,/not_attested/);
    else assert.deepEqual(await exchange,{access:'fake-access',until:now+3000000,scope:'accounts'});
    assert.equal(calls.length,1);
  }
});

test('authorization code may be exchanged once across distinct flows and gateway instances',async () => {
  const retained = new Set(), keys = [];
  const receive = async (_url,{body}) => {
    const [cmd,key,v,nx,px,ttl] = JSON.parse(body);
    assert.deepEqual([cmd,v,nx,px],['SET','1','NX','PX']);
    keys.push({key,ttl});
    const first = !retained.has(key);
    retained.add(key);
    return {ok:true,json:async()=>({result:first?'OK':null})};
  };
  const configRedis={origin:'https://fake-redis.upstash.io',token:'only-placeholder-token',now:()=>now,fetcher:receive};
  const seen=[];
  const makeHandler=()=>fixture({
    claimOnce:redisClaimOnce(configRedis),
    exchange:async ({code})=>{
      seen.push(code);
      throw new Error('provider intentionally unavailable');
    },
  }).handler;
  const a=makeHandler(), b=makeHandler();
  const [one,two]=await Promise.all([flow(a),flow(b)]);
  const send=(handler,{params,cookie})=>request(handler,prefix+'/callback'+params,{headers:{cookie}});
  const both=await Promise.all([send(a,one),send(b,two)]);
  assert.deepEqual(both.map(result=>result.code),[400,400]);
  assert.deepEqual(seen,['fixture']);
  assert.deepEqual(keys.map(({ttl})=>ttl).sort(),['180000','180000','660000','660000']);
  assert.equal(retained.size,3);
  const restart=makeHandler();
  assert.equal((await send(restart,await flow(restart))).code,400);
  assert.deepEqual(seen,['fixture']);
});
test('mismatched and expired state cannot reserve credentials or reach cTrader',async () => {
  let time=now;
  const attempts=[];
  const {handler}=fixture({now:()=>time,claimOnce:async (...args)=>{attempts.push(args);return true;},
    exchange:async ()=>assert.fail('unvalidated flow reached cTrader')});
  const {params,cookie}=await flow(handler);
  const requestWithCookie={headers:{cookie}};
  const mismatch=new URLSearchParams(params);
  mismatch.set('state','0'.repeat(43));
  assert.equal((await request(handler,prefix+'/callback?'+mismatch,requestWithCookie)).code,400);
  time+=600000;
  assert.equal((await request(handler,prefix+'/callback'+params,requestWithCookie)).code,400);
  assert.deepEqual(attempts,[]);
});

test('trade POST routes and trading OAuth exchange are denied before any broker call',async () => {
  const {handler,calls}=fixture();
  for (const path of ['/v1/orders','/v1/order','/v1/positions','/v1/candles']) {
    const reply = await request(handler,path,{method:'POST',headers:{'content-type':'application/json'},
      body:'{"operation":"trade"}'});
    assert.equal(reply.code,404);
  }
  const ports=createStrictBrokerPorts({
    upstream:{channel:()=>assert.fail('broker socket opened')},
    clientId:'9',clientSecret:'fixture',
    fetcher:async ()=>assert.fail('OAuth token endpoint called'),
  });
  await assert.rejects(ports.exchange({code:'fixture',redirectUri:config.origin+prefix+'/callback',
    scope:'trading'}),/scope_rejected/);
  assert.deepEqual(calls,[]);
});
