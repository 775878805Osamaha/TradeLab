import test from 'node:test';
import assert from 'node:assert/strict';
import {randomBytes} from 'node:crypto';
import {bootstrapChallenge} from './bootstrap-challenge.mjs';
const nonce=()=>randomBytes(32).toString('base64url');

test('a lost write response cannot mint another nonce or spend it twice',async()=>{
  for(const failure of ['issue','consume','cancel','late']){
    const controller=new AbortController();
    let time=300,raw=null,missing=true;
    const pins={sessionId:nonce(),authorizationEpoch:nonce(),installation:nonce(),now:()=>time,
      async command([op,key,value,condition,expected,expiry]){
        assert.equal(op,'SET');
        assert.match(key,/^tl-preview:ep39-b:identity:bootstrap:[a-f0-9]{64}$/);
        if(condition==='NX'){
          assert.deepEqual([expected,expiry],['PX','120000']);
          if(raw!==null)return null;
          raw=value;
          for(const x of [pins.sessionId,pins.authorizationEpoch,pins.installation])
            assert.ok(!raw.includes(x));
          if(failure==='issue')throw Error('lost');
        }else{
          assert.deepEqual([condition,expiry],['IFEQ','KEEPTTL']);
          if(expected!==raw)return null;
          raw=value;
          if(failure==='cancel')controller.abort();
          if(failure==='late')time=600;
          if(failure==='consume'&&missing){missing=false;throw Error('lost');}
        }
        return 'OK';
      }};
    const gate=bootstrapChallenge(pins);
    assert.equal(await gate.issue(300),null);
    assert.equal(await gate.issue(120301),null);
    if(failure==='issue')await assert.rejects(gate.issue(600));
    else{
      const ticket=await gate.issue(600);
      assert.ok(!raw.includes(ticket.nonce));
      assert.equal(await bootstrapChallenge({...pins,sessionId:nonce()}).consume(ticket),false);
      const result=gate.consume(ticket,controller.signal);
      if(failure==='late')assert.equal(await result,false);else await assert.rejects(result);
      assert.equal(raw,'used');
      assert.equal(await bootstrapChallenge(pins).consume(ticket),false);
    }
    assert.equal(await bootstrapChallenge(pins).issue(1600),null);
  }
});
