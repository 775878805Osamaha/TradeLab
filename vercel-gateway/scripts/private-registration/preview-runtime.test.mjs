import {test} from 'node:test';
import assert from 'node:assert/strict';
import {randomBytes} from 'node:crypto';
import {previewRegistrationPorts} from './preview-runtime.mjs';
import {identityPrefix} from './identity-stages.mjs';
import {runtimeProof} from '../preview-runtime-proof.mjs';
import {createOwnerDeploymentRuntime} from '../../preview-ctrader-host/vercel/owner-runtime.mjs';
import {bootstrapChallenge} from './bootstrap-challenge.mjs';

const nonce=()=>randomBytes(32).toString('base64url');
function env(){
  return {VERCEL_ENV:'preview',VERCEL_PROJECT_ID:'prj_5IwFEeLP9unCEBYWaKXcFvaGfbgm',
    TL_EP39_PREVIEW_B_REDIS_URL:'https://fixture.upstash.io',TL_EP39_PREVIEW_B_STORAGE:'shared-restricted',
    TL_EP39_PREVIEW_B_REDIS_TOKEN:nonce(),TL_EP39_PREVIEW_B_IDENTITY_TOKEN:nonce(),
    TL_EP39_PREVIEW_B_VAULT_KEY_B64:randomBytes(32).toString('base64')};
}
function fixture(){
  const rows=new Map();
  return async(url,options)=>{
    const [op,k,v,mode,arg]=JSON.parse(options.body);
    assert.equal(url,'https://fixture.upstash.io');
    let result=null;
    if(op==='GET')result=rows.get(k)??null;
    else if(mode==='NX'&&!rows.has(k)||mode==='IFEQ'&&rows.get(k)===arg){
      rows.set(k,v);result='OK';
    }
    return Response.json({result});
  };
}
test('only explicit separate Preview bindings can construct private ports',()=>{
  const e=env(),opts={attest:async()=>null};
  assert.equal(createOwnerDeploymentRuntime(e),null);
  for(const name of Object.keys(e))assert.throws(()=>previewRegistrationPorts({...e,[name]:undefined},opts));
  for(const name of ['KV_URL','KV_REST_API_URL','KV_REST_API_TOKEN','UPSTASH_REDIS_REST_TOKEN',
     'REDIS_URL','PREVIEW_CTRADER_OWNER_DATA_ENABLED','CTRADER_CLIENT_ID','TL_EP39_PREVIEW_B_OTHER'])
    assert.throws(()=>previewRegistrationPorts({...e,[name]:''},opts));
  for(const patch of [{VERCEL_ENV:'production'},{TL_EP39_PREVIEW_B_STORAGE:'legacy'},
    {TL_EP39_PREVIEW_B_IDENTITY_TOKEN:e.TL_EP39_PREVIEW_B_REDIS_TOKEN},
    {TL_EP39_PREVIEW_B_VAULT_KEY_B64:Buffer.alloc(32).toString('base64')}])
    assert.throws(()=>previewRegistrationPorts({...e,...patch},opts));
  assert.throws(()=>previewRegistrationPorts(e));
  const origin='https://tradelab-ctrader-preview-ro.vercel.app';
  const prod={...e,VERCEL_ENV:'production',PREVIEW_CTRADER_OWNER_DATA_ENABLED:'true',
    PREVIEW_CTRADER_ORIGIN:origin,PREVIEW_CTRADER_REGISTERED_CALLBACK:origin+'/auth/ctrader/preview34/callback',
    PREVIEW_CTRADER_REGISTERED_APPLICATION_ID:'46509',PREVIEW_CTRADER_STAGE_LINKS_SIGNER_VERIFIED:'true',
    PREVIEW_CTRADER_CLIENT_ID:'46509_offline'};
  for(const role of ['CALLBACK','MOBILE','HANDOFF','VAULT'])
    prod['PREVIEW_CTRADER_OWNER_'+role+'_KEY_B64']=randomBytes(32).toString('base64');
  assert.throws(()=>createOwnerDeploymentRuntime(prod),/mixed_storage/);
});
test('read-only inventory and expiring stage operations expose no grant or arbitrary write port',async()=>{
  let calls=0;
  const {market,stageCommand}=previewRegistrationPorts(env(),{attest:async()=>assert.fail(),
    fetcher:async()=>{calls++;throw Error('offline');}});
  assert.deepEqual(Object.keys(market),['inspectStored','verifiedAccessWindow']);
  const k=identityPrefix+'bootstrap:'+'f'.repeat(64);
  for(const a of [['GET','tl-preview:demo-view-vault:'+nonce()],['GET',identityPrefix+'owner'],
    ['SET',k,'x'],['SET',k,'x','NX','PX','120001'],['SET',k,'x','IFEQ','x','KEEPTTL'],
    ['SET',k,'used','IFEQ','old','PX','60'],['DEL',k],['EVAL',k]])
    await assert.rejects(stageCommand(a));
  assert.equal(calls,0);
  assert.equal(await market.inspectStored(nonce(),'1'),'unknown');
  assert.equal(calls,1);
});
test('operator can spend a private challenge through the restricted adapter only once',async()=>{
  const ports=previewRegistrationPorts(env(),{fetcher:fixture(),attest:async()=>assert.fail()});
  const c=bootstrapChallenge({sessionId:nonce(),installation:nonce(),authorizationEpoch:nonce(),command:ports.stageCommand});
  const t=await c.issue(Date.now()+10000);
  assert.ok(t);
  assert.deepEqual((await Promise.all([c.consume(t),c.consume(t)])).sort(),[false,true]);
});
test('one-shot hosted diagnostic is finite, synthetic, replay resistant and refuses wrong environments',async()=>{
  const e=env(),run=randomBytes(32).toString('hex'),end=Date.now()+50000,send=fixture();
  const result=await runtimeProof(e,end,run,send);
  assert.equal(result.status,'synthetic_only');
  assert.ok(Object.values(result.checks).every(x=>x===true));
  assert.equal((await runtimeProof(e,end,run,send)).status,'blocked');
  for(const [bad,deadline] of [[{...e,VERCEL_ENV:'production'},end],[e,Date.now()-1]]){
    let attempted=false;
    const report=await runtimeProof(bad,deadline,run,async()=>{attempted=true;});
    assert.equal(report.status,'blocked');assert.equal(attempted,false);
  }
});
