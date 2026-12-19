import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash,randomBytes} from 'node:crypto';
import {createOwnerHandoff,createRedisOwnerHandoffStore,createDurableOwnerDelivery} from './owner-data-handoff.mjs';
const verifier='v'.repeat(64);
const challenge=createHash('sha256').update(verifier).digest('base64url');
test('sealed owner data handoff is verifier-bound and can be redeemed once across instances',async()=>{
  const cells=new Map();let now=100000;
  const makeStore=()=>createRedisOwnerHandoffStore({origin:'https://offline-test.upstash.io',
    token:'offline-test-redis-token',fetcher:async (_url,{body,redirect})=>{
      assert.equal(redirect,'error');
      const [op,k,v,...rest]=JSON.parse(body);
      let result;
      if(op==='SET'){
        assert.deepEqual(rest,['NX','PX','60000']);
        if(cells.has(k))result=null;else{cells.set(k,v);result='OK';}
      }else if(op==='GET')result=cells.get(k)??null;
      else if(op==='EVAL'){
        const [key,old]=rest; assert.equal(v,1);
        result=cells.get(key)===old&&cells.delete(key)?1:0;
      }else assert.fail(op);
      return {ok:true,json:async()=>({result})};
    }});
  const encryptionKey=randomBytes(32);
  const make=()=>createOwnerHandoff({store:makeStore(),encryptionKey,now:()=>now});
  const a=make(),b=make(),credential='header.opaque.signature';
  const target=new URL(await a.publish({credential,expiresUtcMs:300000,appChallenge:challenge}));
  assert.equal(target.search,'');
  assert.equal(target.href.includes(credential),false);
  const ticket=target.hash.slice('#data_ticket='.length);
  assert.match(ticket,/^[A-Za-z0-9_-]{43}$/);
  assert.equal(JSON.stringify([...cells]).includes(credential),false);
  assert.equal([...cells.keys()][0].includes(ticket),false);
  await assert.rejects(b.redeem({ticket,verifier:'x'.repeat(43)}),/invalid_owner_handoff/);
  assert.equal(cells.size,1);
  const results=await Promise.allSettled([a.redeem({ticket,verifier}),b.redeem({ticket,verifier})]);
  assert.deepEqual(results.filter(x=>x.status==='fulfilled').map(x=>x.value),
    [{credential,expiresUtcMs:300000}]);
  assert.equal(results.filter(x=>x.status==='rejected').length,1);
  const second=new URL(await a.publish({credential,expiresUtcMs:300000,appChallenge:challenge}));
  now+=60000;
  await assert.rejects(b.redeem({ticket:second.hash.slice('#data_ticket='.length),verifier}),/invalid_owner_handoff/);
});
test('failed handoff revokes the newly persisted app session',async()=>{
  const seen=[];
  const flow=createDurableOwnerDelivery({admission:{
    completeOwnerGrant:async (_context,_callback,_signal,config)=>{
      assert.equal(config.requireAppChallenge,true);
      return {credential:'offline.owner.token',expiresUtcMs:200000,appChallenge:challenge};
    },
    revokeMobileSession:async credential=>seen.push(credential),
  },handoff:{publish:async()=>{throw Error('store_unavailable');},redeem:()=>assert.fail()}});
  await assert.rejects(flow.onVerifiedCallback({},{}),/store_unavailable/);
  assert.deepEqual(seen,['offline.owner.token']);
});
test('cancelled handoff publication removes its exact undelivered record and retires its session',async()=>{
  const request=new AbortController(),cells=new Map([['incumbent','existing']]),revoked=[];
  const store={
    async putOnce(id,record,_ttl,signal){
      assert.equal(signal,request.signal);
      cells.set(id,record);
      request.abort();
      return true;
    },
    async consume(id,record,signal){
      assert.notEqual(signal,request.signal);
      assert.equal(signal.aborted,false);
      return cells.get(id)===record&&cells.delete(id);
    },
    async read(id){return cells.get(id)??null;},
  };
  const handoff=createOwnerHandoff({store,encryptionKey:randomBytes(32),now:()=>100000});
  const grant={credential:'offline.owner.token',expiresUtcMs:200000,appChallenge:challenge};
  const flow=createDurableOwnerDelivery({admission:{
    completeOwnerGrant:async()=>grant,
    revokeMobileSession:async token=>revoked.push(token),
  },handoff});
  await assert.rejects(flow.onVerifiedCallback({}, {}, request.signal),{name:'AbortError'});
  assert.deepEqual([...cells],[['incumbent','existing']]);
  assert.deepEqual(revoked,[grant.credential]);
});
test('ambiguous handoff store reply cleans exact bytes, but a definite collision is untouched',async()=>{
  for(const ambiguous of [true,false]){
    const cells=new Map();
    let cleanups=0;
    const handoff=createOwnerHandoff({now:()=>100000,encryptionKey:randomBytes(32),store:{
      async putOnce(id,record){
        cells.set(id,ambiguous?record:'other writer');
        if(ambiguous)throw Error('response_lost');
        return false;
      },
      async consume(id,expected){
        cleanups++;
        return cells.get(id)===expected&&cells.delete(id);
      },
      async read(id){return cells.get(id)??null;},
    }});
    await assert.rejects(handoff.publish({credential:'offline.owner.token',
      expiresUtcMs:200000,appChallenge:challenge}),ambiguous?/response_lost/:/invalid_owner_handoff/);
    assert.equal(cleanups,ambiguous?1:0);
    assert.deepEqual([...cells.values()],ambiguous?[]:['other writer']);
  }
});
