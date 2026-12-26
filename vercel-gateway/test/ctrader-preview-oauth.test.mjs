import test from 'node:test';
import assert from 'node:assert/strict';
import { createPreview34OAuth } from '../ctrader-preview-oauth.mjs';
import { randomToken, hash, sealedCodec } from '../session.mjs';

const conf = Object.freeze({
  enabled:true,origin:'https://preview.example.test',productionOrigin:'https://production.example.test',
  clientId:'42',productionClientId:'43',packageName:'com.tradelab.engineeringpreview34',
  signer:Array(32).fill('AB').join(':'),encryptionSalt:Buffer.alloc(32,1).toString('base64'),
  brokerSecret:'synthetic-test-key-not-real',
});
function fixture(changes={}) {
  let at = 50_000;
  const uses = new Set(), exchanged = [];
  const engine = createPreview34OAuth({...conf,...changes},{
    now:()=>at,
    async exchange(data){
      exchanged.push(data);
      return {access:'synthetic-access',refresh:'synthetic-must-be-discarded',
        until:900_000,scope:data.code==='forbidden'?'trading':'accounts'};
    },
    async claimOnce(ns,nonce){
      const k=ns+':'+nonce;
      if(uses.has(k))return false;
      uses.add(k);
      return true;
    },
  });
  const verifier = randomToken(), flow = engine.begin(hash(verifier));
  const u = new URL(flow.url);
  return {engine,flow,verifier,u,exchanged,uses,step(ms){at+=ms;},
    callbacks: (extra={}) => engine.callback({cookie:flow.cookie,
      state:u.searchParams.get('state'),code:'synthetic-code',...extra})};
}
const ticketFrom = ({link}) => new URLSearchParams(new URL(link).hash.slice(1)).get('ticket');

test('explicit gate, no current production client/origin/package alias or arbitrary origin', () => {
  for(const invalid of [{enabled:false},{origin:conf.productionOrigin},
    {clientId:conf.productionClientId},{packageName:'com.tradelab.engineeringpreview33'},
    {origin:'http://preview.example.test'},{origin:'https://preview.example.test/child'},
    {origin:'https://preview.example.test:444'},{signer:'no'},{encryptionSalt:'no'}]) {
    assert.throws(()=>fixture(invalid));
  }
});
test('bound read-only OAuth; verified HTTPS-only handoff and dedicated Android association', async () => {
  const f = fixture();
  assert.equal(f.u.origin,'https://id.ctrader.com');
  assert.equal(f.u.searchParams.get('scope'),'accounts');
  assert.equal(f.u.searchParams.get('client_id'),'42');
  assert.equal(f.u.searchParams.get('redirect_uri'),f.engine.callbackUri);
  assert.equal(f.u.searchParams.get('state').length,43);
  assert.equal(f.engine.association[0].target.package_name,conf.packageName);
  assert.deepEqual(f.engine.association[0].target.sha256_cert_fingerprints,[conf.signer]);
  const callback = await f.callbacks();
  const link = new URL(callback.link);
  assert.equal(link.origin,conf.origin);
  assert.equal(link.search,'');
  assert.equal(link.pathname,'/tradelab-preview34/ctrader-return');
  assert.equal(callback.link.startsWith('tradelab:'),false);
  assert.deepEqual(f.exchanged,[{code:'synthetic-code',redirectUri:f.engine.callbackUri,scope:'accounts'}]);
  const ticket=ticketFrom(callback);
  const reply=await f.engine.redeem({ticket,verifier:f.verifier});
  assert.equal(reply.permission,'read_only');
  assert.deepEqual(f.engine.readOnlyLease(reply.sessionToken),
    {access:'synthetic-access',expires:900_000,scope:'accounts'});
});
test('wrong/absent provider state and mismatched verifier do not consume credentials',async()=>{
  const f=fixture();
  await assert.rejects(f.callbacks({state:undefined}),/invalid_preview/);
  await assert.rejects(f.callbacks({state:randomToken()}),/invalid_preview/);
  assert.equal(f.uses.size,0);
  assert.equal(f.exchanged.length,0);
  const ticket=ticketFrom(await f.callbacks());
  await assert.rejects(f.engine.redeem({ticket,verifier:randomToken()}),/invalid_preview/);
  const usedTypes = () => [...f.uses].map(key => key.split(':')[0].split('.').at(-1));
  assert.deepEqual(usedTypes(),['flow','code']);
  await f.engine.redeem({ticket,verifier:f.verifier});
  assert.deepEqual(usedTypes(),['flow','code','handoff']);
});
test('callback and redemption races permit only one exchange/lease',async()=>{
  const f=fixture();
  const calls=await Promise.allSettled([f.callbacks(),f.callbacks()]);
  const winners=calls.filter(x=>x.status==='fulfilled');
  assert.equal(winners.length,1);
  assert.equal(f.exchanged.length,1);
  const ticket=ticketFrom(winners[0].value);
  const redeem=()=>f.engine.redeem({ticket,verifier:f.verifier});
  assert.equal((await Promise.allSettled([redeem(),redeem()]))
    .filter(x=>x.status==='fulfilled').length,1);
});
test('oversized, malformed, altered, expired or legacy credentials are rejected',async()=>{
  const f=fixture();
  await assert.rejects(f.callbacks({code:'x'.repeat(2049)}),/invalid_preview/);
  await assert.rejects(f.callbacks({cookie:f.flow.cookie+'x'}),/invalid_preview/);
  const legacy=sealedCodec(conf.encryptionSalt,conf.brokerSecret);
  const ticket=ticketFrom(await f.callbacks());
  const reply=await f.engine.redeem({ticket,verifier:f.verifier});
  assert.throws(()=>legacy.open(reply.sessionToken));
  assert.throws(()=>f.engine.readOnlyLease(legacy.seal({scope:'accounts'})));
  f.step(900_000);
  assert.throws(()=>f.engine.readOnlyLease(reply.sessionToken));
  await assert.rejects(f.callbacks(),/invalid_preview/);
  const expired=fixture();
  const prior=ticketFrom(await expired.callbacks());
  expired.step(120_000);
  await assert.rejects(expired.engine.redeem({ticket:prior,verifier:expired.verifier}),/invalid_preview/);
});
test('an upstream trading or unconfirmed scope cannot obtain a handoff',async()=>{
  const f=fixture();
  await assert.rejects(f.callbacks({code:'forbidden'}),/invalid_preview/);
  assert.equal(f.exchanged[0].scope,'accounts');
});

test('validated routing and store hooks cannot be swapped after construction',async()=>{
  const config={...conf}, services={
    now:()=>1,
    async exchange(){return {access:'synthetic',scope:'accounts',until:500_000};},
    async claimOnce(){return true;},
  };
  const engine=createPreview34OAuth(config,services);
  config.clientId=conf.productionClientId;
  config.signer='no';
  services.exchange=()=>{throw new Error('wrong exchange');};
  services.claimOnce=()=>{throw new Error('wrong claim');};
  const flow=engine.begin(hash(randomToken()));
  const params=new URL(flow.url).searchParams;
  assert.equal(params.get('client_id'),conf.clientId);
  assert.deepEqual(engine.association[0].target.sha256_cert_fingerprints,[conf.signer]);
  await engine.callback({cookie:flow.cookie,state:params.get('state'),code:'synthetic'});
});
