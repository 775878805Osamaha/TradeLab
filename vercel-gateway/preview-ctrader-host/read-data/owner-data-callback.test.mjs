import test from 'node:test';
import assert from 'node:assert/strict';
import {createOwnerDataCallback} from './owner-data-callback.mjs';

const callback='https://tradelab-ctrader-preview-ro.vercel.app/auth/ctrader/preview34/callback';
const challenge='Z'.repeat(43),invite='Q'.repeat(43);
const config={clientId:'46509_fixture',key:Buffer.alloc(32,4),
  consumeOwnerInvitation:async (ctx,input)=>ctx?.trusted&&input.invite===invite?{
    owner:'owner-test',account:42,demo:true,permission:'SCOPE_VIEW',challenge,expiresUtcMs:20000,
  }:null};
const req=(url,cookie)=>new Request(url,{headers:{cookie}});

test('only admitted DEMO owner and exact app challenge can bind OAuth state',async()=>{
  const flow=createOwnerDataCallback({...config,now:()=>10000});
  assert.equal(await flow.issue({}, {challenge,invite}),null);
  assert.equal(await flow.issue({trusted:true},{challenge:'V'.repeat(43),invite}),null);
  const {location,setCookie}=await flow.issue({trusted:true},{challenge,invite});
  assert.match(setCookie,/; Path=\/; Secure; HttpOnly; SameSite=Lax$/);
  const target=new URL(location);
  assert.equal(target.origin,'https://id.ctrader.com');
  assert.equal(target.searchParams.get('redirect_uri'),callback);
  assert.equal(target.searchParams.get('scope'),'accounts');
  assert.equal(location.includes(invite),false);
  assert.equal(location.includes(challenge),false);
  const state=target.searchParams.get('state');
  const raw=setCookie.split(';')[0],url=callback+'?state='+state+'&code=fixture-code';
  const otherProcess=createOwnerDataCallback({...config,now:()=>11000});
  assert.deepEqual(await otherProcess.authorizeCallback(null,req(url,raw)),{
    owner:'owner-test',account:42,expires:20000,appChallenge:challenge,code:'fixture-code',
    scope:'accounts',redirectUri:callback,
  });
  for(const [u,c] of [[url+'#x',raw],[url+'&state='+state,raw],[url,raw+'A'],
    [url,raw+'; '+raw],[url.replace(state,'M'.repeat(43)),raw],
    [url.replace('tradelab-ctrader-preview-ro','wrong-host'),raw]]) {
    assert.equal(await otherProcess.authorizeCallback(null,req(u,c)),null);
  }
  const expired=createOwnerDataCallback({...config,now:()=>20000});
  assert.equal(await expired.authorizeCallback(null,req(url,raw)),null);
});

test('callback can redirect only to the approved App Link with the opaque ticket fragment',async()=>{
  const {createOwnerDataCallbackResponse}=await import('./owner-data-callback.mjs');
  const flow=createOwnerDataCallback({...config,now:()=>10000});
  const app='https://tradelab-ctrader-preview-ro.vercel.app/tradelab-preview34/ctrader-return';
  const grant=await flow.issue({trusted:true},{challenge,invite});
  const state=new URL(grant.location).searchParams.get('state');
  const inbound=req(callback+'?state='+state+'&code=witness',grant.setCookie.split(';')[0]);
  let result=app+'#data_ticket='+'A'.repeat(43);
  const handle=createOwnerDataCallbackResponse({enabled:true,flow,delivery:{
    async onVerifiedCallback(context,request,signal){
      if(!await flow.authorizeCallback(context,request,signal))throw Error('invalid');
      return result;
    },
  }});
  const ok=await handle(inbound);
  assert.equal(ok.status,303);
  assert.equal(ok.headers.get('location'),result);
  assert.equal(ok.headers.get('cache-control'),'no-store');
  assert.match(ok.headers.get('set-cookie'),/Max-Age=0/);
  assert.equal((await createOwnerDataCallbackResponse()(inbound)).status,404);
  for(const bad of [app+'?token=leaked',app+'#token=leaked',
    result.replace('tradelab-ctrader-preview-ro','wrong-host')]){
    result=bad;
    assert.equal((await handle(inbound)).status,404);
  }
  assert.equal((await handle(req(callback,'bad'))).status,404);
});
