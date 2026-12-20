import test from 'node:test';
import assert from 'node:assert/strict';
import {Buffer} from 'node:buffer';
import {createProtectedOwnerConnect} from './owner-connect-page.mjs';
import {createOwnerDataCallback} from './owner-data-callback.mjs';
import {createOwnerSelfServiceCandidate} from '../vercel/owner-self-service-candidate.mjs';
import {deploymentPaths,ownerConnectPaths} from '../vercel/owner-entry.mjs';

const origin='https://tradelab-ctrader-preview-ro.vercel.app';
const path=origin+'/auth/ctrader/preview34/owner-connect';
const callback=origin+'/auth/ctrader/preview34/callback';
const challenge=Buffer.alloc(32,1).toString('base64url');
const ceremony=Buffer.alloc(32,2).toString('base64url');
const browser=Buffer.alloc(32,3).toString('base64url');
const clientId='46509_offline-test';

test('candidate requires protected admission, uses official accounts grant, and shares branded callback',async()=>{
  let admitted=false,approved=true,used=false,fresh=true;
  const proof={
    ownerAvailable:async()=>true, discardUnpublishedChallenge:async()=>{},
    begin:async()=>({browser,options:{challenge:ceremony,rpId:new URL(origin).hostname,
      userVerification:'required',allowCredentials:[]}}),
    finish:async token=>token===browser&&!used?{appChallenge:challenge,demo:true,permission:'SCOPE_VIEW'}:null,
    consumeProof:async()=>{used=true;return {appChallenge:challenge,demo:true,permission:'SCOPE_VIEW',
      owner:'fixture-owner',account:77,epoch:browser,expiresUtcMs:40000};},
    revalidateBinding:async()=>fresh,
  };
  const flow=createOwnerDataCallback({clientId,key:Buffer.alloc(32,8),passkeyAuthority:proof,
    consumeOwnerInvitation:async()=>null,now:()=>10000});
  const {handle}=createProtectedOwnerConnect({clientId,flow,proof,isQualified:async()=>approved,
    authorizeBrowser:async()=>admitted});
  const get=suffix=>handle(new Request(path+suffix));
  const post=(suffix,payload,cookie)=>handle(new Request(path+suffix,{method:'POST',headers:{
    'Origin':origin,'Sec-Fetch-Site':'same-origin','Content-Type':'application/json',
    ...(cookie?{Cookie:cookie}:{}),
  },body:JSON.stringify(payload)}));
  assert.equal((await get('')).status,404);
  assert.equal((await post('/options',{challenge})).status,404);
  admitted=true;
  assert.equal((await get('/readiness')).status,200);
  const page=await get('');
  assert.equal(page.status,200);
  assert.match(page.headers.get('content-security-policy'),/frame-ancestors 'none'/);
  const html=await page.text();
  assert.match(html,/تحقق وتابع إلى cTrader/);
  assert.doesNotMatch(html,/<form|<input|client_secret/);
  const script=/<script nonce="([^"]+)">([\s\S]+)<\/script>/.exec(html);
  assert.ok(script);
  assert.match(page.headers.get('content-security-policy'),new RegExp('nonce-'+script[1].replace(/[+]/g,'\\+')));
  assert.doesNotThrow(()=>new Function(script[2]));
  let options=await post('/options',{challenge});
  assert.equal(options.status,200);
  assert.equal((await options.json()).userVerification,'required');
  let verify=await post('/verify',{challenge,response:{}},options.headers.getSetCookie()[0].split(';')[0]);
  assert.equal(verify.status,200);
  const target=new URL((await verify.json()).location);
  assert.equal(target.origin+target.pathname,'https://id.ctrader.com/my/settings/openapi/grantingaccess/');
  assert.equal(target.searchParams.get('client_id'),clientId);
  assert.equal(target.searchParams.get('scope'),'accounts');
  assert.equal(target.searchParams.get('product'),'web');
  assert.equal(target.searchParams.get('redirect_uri'),callback);
  assert.equal(verify.headers.getSetCookie().length,2);
  const cookie=verify.headers.getSetCookie()[1].split(';')[0];
  const returned=()=>new Request(callback+'?'+new URLSearchParams({
    state:target.searchParams.get('state'),code:'offline-code',
  }),{headers:{cookie}});
  const grant=await flow.authorizeCallback(null,returned());
  assert.equal(grant.account,77);
  assert.equal(await flow.revalidateGrant(grant),true);
  assert.equal((await post('/verify',{challenge,response:{}},options.headers.getSetCookie()[0].split(';')[0])).status,404);
  fresh=false;approved=false;
  assert.equal(await flow.authorizeCallback(null,returned()),null);
  assert.equal((await get('/readiness')).status,404);
});

test('candidate is not added to the public route inventory and cannot start without host ports',()=>{
  assert.ok(ownerConnectPaths.every(p=>!deploymentPaths.includes(p)));
  assert.throws(()=>createOwnerSelfServiceCandidate(),/owner_connect_host_admission_required/);
  assert.throws(()=>createProtectedOwnerConnect({clientId:'46509'}),/owner_connect_not_qualified/);
  assert.throws(()=>createProtectedOwnerConnect({clientId:'46509_fixture'}),/owner_connect_not_qualified/);
});
