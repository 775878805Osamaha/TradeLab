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
