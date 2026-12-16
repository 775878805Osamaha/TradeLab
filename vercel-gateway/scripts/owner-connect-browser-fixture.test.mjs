import assert from 'node:assert/strict';
import test from 'node:test';
import {createPrivateOwnerConnectFixture} from './owner-connect-fixture.mjs';
import {createOwnerConnectBrowserFixture} from './owner-connect-browser-fixture.mjs';

const origin='https://tradelab-ctrader-preview-ro.vercel.app';
const path='/auth/ctrader/preview34/owner-connect';
const rpId=new URL(origin).hostname;
const token=n=>Buffer.alloc(32,n).toString('base64url');
const appChallenge=token(1);
const browserCookie=token(7);
const nativeOptions={
  rpId,challenge:token(8),userVerification:'required',allowCredentials:[],
};
const assertion={type:'public-key',id:'fixture',rawId:'fixture',
  response:{clientDataJSON:'fixture',authenticatorData:'fixture',signature:'fixture'}};
function authorizedFixtureUrl(client='46509_fixture'){
  const url=new URL('https://id.ctrader.com/my/settings/openapi/grantingaccess/');
  url.search=new URLSearchParams({
    state:token(4),product:'web',client_id:client,scope:'accounts',
    redirect_uri:origin+'/auth/ctrader/preview34/callback',
  });
  return url.href;
}
function make({href=origin+path+'#challenge='+appChallenge,client,credentialHook,
               verifyHook,replyHook}={}){
  const requests=[],events=[],location={href};
  let active=true,cookie='',minted=0;
  const controller=createPrivateOwnerConnectFixture({
    qualifiedFixture:async()=>true,authorizeBrowser:async()=>active,
    proof:{
      discardUnpublishedChallenge:async()=>{},
      ownerAvailable:async()=>true,
      begin:async challenge=>{
        assert.equal(challenge,appChallenge);
        return {browser:browserCookie,options:nativeOptions};
      },
      finish:async (current,response)=>{
        assert.equal(current,browserCookie);
        assert.deepEqual(response,assertion);
        return {appChallenge,demo:true,permission:'SCOPE_VIEW'};
      },
    },
    flow:{issueFromPasskey:async ()=>{
      minted++;
      return {location:authorizedFixtureUrl(client),
        setCookie:'__Host-tl-ct-owner-data=fixture; Max-Age=90; Path=/; Secure; HttpOnly; SameSite=Lax'};
    }},
  });
  const browser=createOwnerConnectBrowserFixture({
    location,history:{replaceState:(state,title,value)=>{
      assert.equal(state,null);
      events.push('strip');
      location.href=new URL(value,location.href).href;
    }},
    PublicKeyCredential:{parseRequestOptionsFromJSON:opts=>{
      events.push('parse');
      assert.deepEqual(opts,nativeOptions);
      return {fixtureOptions:true};
    }},
    navigator:{credentials:{get:async req=>{
      events.push('native');
      assert.deepEqual(req.publicKey,{fixtureOptions:true});
      assert.equal(req.signal.aborted,false);
      await credentialHook?.();
      return {toJSON(){events.push('encode');return assertion;}};
    }}},
    allowed:async()=>active,
    fetcher:async (relative,init)=>{
      const suffix=relative.slice(path.length);
      requests.push(suffix);
      events.push(suffix.slice(1));
      assert.equal(location.href,origin+path);
      assert.equal(init.credentials,'same-origin');
      assert.equal(init.redirect,'error');
      assert.equal(init.cache,'no-store');
      assert.equal(init.referrerPolicy,'no-referrer');
      const input=new Request(origin+relative,{...init,
        headers:{...init.headers,Origin:origin,'Sec-Fetch-Site':'same-origin',
          ...(cookie?{Cookie:cookie}:{})}});
      const response=await controller(input);
      if(suffix==='/options')
        cookie=(response.headers.get('set-cookie')??'').split(';',1)[0];
      await (suffix==='/verify'?verifyHook?.():undefined);
      return replyHook?replyHook(response,suffix):response;
    },
  });
  return {browser,requests,events,location,get minted(){return minted;},
    revoke(){active=false;}};
}

test('strips challenge fragment then uses native options, assertion JSON and exact local verify',async()=>{
  const flow=make();
  assert.deepEqual(flow.events,['strip']);
  assert.deepEqual(await flow.browser.run(),
    {status:'verified_fixture',location:authorizedFixtureUrl()});
  assert.deepEqual(flow.events,['strip','options','parse','native','encode','verify']);
  assert.equal(flow.location.href,origin+path);
  assert.deepEqual(await flow.browser.run(),{status:'unavailable'});
  assert.equal(flow.minted,1);
});

test('invalid exact-origin fragments are removed without any requests',()=>{
  const flow=make({href:origin+path+'#challenge=malformed'});
  assert.equal(flow.browser,null);
  assert.equal(flow.location.href,origin+path);
  assert.deepEqual(flow.requests,[]);
  const foreign=make({href:'https://fixture.invalid'+path+'#challenge='+appChallenge});
  assert.equal(foreign.browser,null);
  assert.deepEqual(foreign.events,[]);
});

test('loss of browser permission before verify does not mint or disclose',async()=>{
  const flow=make({credentialHook:()=>flow.revoke()});
  assert.deepEqual(await flow.browser.run(),{status:'unavailable'});
  assert.deepEqual(flow.requests,['/options']);
  assert.equal(flow.minted,0);
});

test('loss of browser permission after verify suppresses even verified output',async()=>{
  const flow=make({verifyHook:()=>flow.revoke()});
  assert.deepEqual(await flow.browser.run(),{status:'unavailable'});
  assert.deepEqual(flow.requests,['/options','/verify']);
  assert.equal(flow.location.href,origin+path);
});

test('fixture refuses production client identities and never navigates',async()=>{
  const flow=make({client:'46509'});
  assert.deepEqual(await flow.browser.run(),{status:'unavailable'});
  assert.equal(flow.location.href,origin+path);
});

test('overlap and a cancelled native operation cannot reach verify',async()=>{
  let started,resume;
  const entered=new Promise(ok=>{started=ok;});
  const waiting=new Promise(ok=>{resume=ok;});
  const flow=make({credentialHook:()=>{started();return waiting;}});
  const pending=flow.browser.run();
  await entered;
  assert.deepEqual(await flow.browser.run(),{status:'unavailable'});
  flow.browser.cancel();
  resume();
  assert.deepEqual(await pending,{status:'unavailable'});
  assert.deepEqual(flow.requests,['/options']);
  assert.equal(flow.minted,0);
});

test('bounded responses reject oversize and non-JSON without native prompts',async()=>{
  for(const reply of [
    ()=>Response.json({payload:'X'.repeat(4096)}),
    ()=>new Response(JSON.stringify(nativeOptions)),
  ]){
    const flow=make({replyHook:reply});
    assert.deepEqual(await flow.browser.run(),{status:'unavailable'});
    assert.deepEqual(flow.events,['strip','options']);
  }
});
