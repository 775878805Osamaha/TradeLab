import test from 'node:test';
import assert from 'node:assert/strict';
import {identityCommand,identityStages} from './identity-stages.mjs';
const installation='a'.repeat(43),sessionId='b'.repeat(43),appChallenge='c'.repeat(43);
const pins={installation,sessionId,appChallenge},id='2'.repeat(64);
test('absent, shared or non-preview identity credentials never reach transport',()=>{
  const env={VERCEL_ENV:'preview',VERCEL_PROJECT_ID:'prj_5IwFEeLP9unCEBYWaKXcFvaGfbgm',
    TL_EP39_PREVIEW_B_STORAGE:'shared-restricted',TL_EP39_PREVIEW_B_REDIS_URL:'https://fixture.upstash.io',
    TL_EP39_PREVIEW_B_REDIS_TOKEN:'fixture-vault-only'};
  for(const delta of [{},{TL_EP39_PREVIEW_B_IDENTITY_TOKEN:env.TL_EP39_PREVIEW_B_REDIS_TOKEN},
    {VERCEL_ENV:'production',TL_EP39_PREVIEW_B_IDENTITY_TOKEN:'fixture-identity-only'}])
    assert.throws(()=>identityCommand({...env,...delta},()=>assert.fail()));
});
test('cancellation, malformed stages, late commits and ambiguous acknowledgements never release a challenge',async()=>{
  for(const mode of ['cancel','malformed','late','lost','readFailure']){
    let clock=100,writes=0;
    const abort=new AbortController();
    const s=identityStages({...pins,now:()=>clock,command:async args=>{
      if(args[0]==='GET'){
        if(mode==='readFailure')throw Error();
        return mode==='malformed'?'invalid':JSON.stringify({expires:200,challenge:'test'});
      }
      writes++;
      assert.equal(args[3],'IFEQ');assert.equal(args[5],'KEEPTTL');
      if(mode==='cancel')abort.abort();
      if(mode==='late')clock=201;
      if(mode==='lost')throw Error();
      return 'OK';
    }});
    const result=s.take(installation,id,abort.signal);
    if(mode==='late')assert.equal(await result,null);else await assert.rejects(result);
    assert.equal(writes,['malformed','readFailure'].includes(mode)?0:1);
  }
});
