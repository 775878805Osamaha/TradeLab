import test from 'node:test';
import assert from 'node:assert/strict';
import {randomBytes} from 'node:crypto';
import {privateHostReceipts} from './private-host-receipt.mjs';
test('cross-cloud receipt is storage-only, bound to the host, short-lived and authenticated',async()=>{
  let time=500000,stored=null;
  const config={origin:'https://offline-test.upstash.io',token:'fixture-auth-token',
    key:randomBytes(32),instance:'X'.repeat(24),now:()=>time,
    fetcher:async (url,{body,redirect})=>{
      assert.equal(url,'https://offline-test.upstash.io');
      assert.equal(redirect,'error');
      const [op,,value,option,ttl]=JSON.parse(body);
      if(op==='SET'){
        assert.equal(option,'PX');assert.equal(ttl,'45000');stored=value;
      }else assert.equal(op,'GET');
      return {ok:true,json:async()=>({result:op==='SET'?'OK':stored})};
    }};
  const sender=privateHostReceipts(config),receiver=privateHostReceipts(config);
  assert.equal(await receiver.verify(),false);
  await assert.rejects(sender.publish({volumeVerified:true,restartWitnessVerified:false}),/not_qualified/);
  await sender.publish({volumeVerified:true,restartWitnessVerified:true});
  assert.equal(await receiver.verify(),true);
  assert.equal(await privateHostReceipts({...config,instance:'Y'.repeat(24)}).verify(),false);
  assert.equal(await privateHostReceipts({...config,key:randomBytes(32)}).verify(),false);
  const original=stored;
  stored=original.replace('500000','400000');
  assert.equal(await receiver.verify(),false);
  stored=original;
  time=545000;
  assert.equal(await receiver.verify(),false);
});
