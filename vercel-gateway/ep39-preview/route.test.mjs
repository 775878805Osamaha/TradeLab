import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {gateway} from './api/index.mjs';
import {deploymentPaths,ownerConnectPaths} from '../preview-ctrader-host/vercel/owner-entry.mjs';
import {createOwnerConnectTransport} from '../preview-ctrader-host/read-data/owner-connect-transport.mjs';
const config=JSON.parse(readFileSync(new URL('./vercel.json',import.meta.url)));
const host='tradelab-ctrader-preview-ro.vercel.app';
const health='/auth/ctrader/preview34/owner-connect/health';
const ready='/auth/ctrader/preview34/owner-connect/readiness';
const preview=gateway({env:{VERCEL_ENV:'preview',VERCEL_URL:'preview.invalid'}});
function hit(fn,url,headers={host:'preview.invalid'},method='GET'){
  let status,body;
  fn({url,headers,method},{writeHead(s,h){status=s;assert.equal(h['Cache-Control'],'no-store')},end(b){body=JSON.parse(b)}});
  return {status,body};
}
test('every owner HTTP route exactly once, no wildcard or order path',()=>{
  assert.deepEqual(config.rewrites.slice(1).map(x=>x.source).sort(),[...deploymentPaths,...ownerConnectPaths,health].sort());
  assert.deepEqual(config.rewrites[0],{source:'/v1/owner-read/quotes',destination:'/api/quotes'});
  assert.ok(config.rewrites.slice(1).every(x=>x.destination==='/api/index'));
});
test('protected preview never qualifies Android',()=>{
  const r=hit(preview,ready);
  assert.equal(r.status,503);
  assert.equal(r.body.enabled,false);
  assert.equal(r.body.demoOnly,true);
  assert.equal(r.body.scope,'accounts');
});
test('reject alias, query injection, authorization, foreign host and wrong method',()=>{
  for(const path of ['/api/index',ready+'?enabled=true','/v1/orders',ready+'#x'])
    assert.equal(hit(preview,path).status,404);
  assert.equal(hit(preview,ready,{host}).status,404);
  assert.equal(hit(preview,ready,{host:'preview.invalid',authorization:'fixture'}).status,404);
  assert.equal(hit(preview,ready,undefined,'POST').status,404);
});
test('production flag alone cannot activate owner access',()=>{
  const fn=gateway({env:{VERCEL_ENV:'production',PREVIEW_CTRADER_OWNER_DATA_ENABLED:'true'}});
  assert.equal(hit(fn,ready,{host}).status,503);
});
test('real transport requires both independent qualification and enrollment; no OAuth',async()=>{
  for(const qualified of [false,true])for(const enrolled of [false,true]){
    const forbidden=()=>assert.fail('unexpected broker action');
    const fn=createOwnerConnectTransport({clientId:'46509_fixture',flow:{issueFromPasskey:forbidden},
      proof:{ownerAvailable:()=>enrolled,discardUnpublishedChallenge:forbidden,begin:forbidden,finish:forbidden},
      isQualified:()=>qualified,authorizeBrowser:forbidden});
    const r=await fn(new Request('https://'+host+ready));
    if(!qualified||!enrolled){assert.notEqual(r.status,200);continue}
    assert.deepEqual(await r.json(),{enabled:true,protocol:'tradelab.ctrader.owner-connect.v1',
      scope:'accounts',ownerVerification:'passkey_uv_required',demoOnly:true});
  }
});

test('preview health is separate from eligibility and unavailable on production',()=>{
  const r=hit(preview,health);
  assert.equal(r.status,200);
  assert.equal(r.body.ownerAccess,'disabled');
  assert.equal(r.body.storage,'not_checked');
  assert.equal(hit(preview,health+'?x').status,404);
  assert.equal(hit(preview,health,undefined,'POST').status,404);
  assert.equal(hit(preview,health,{host:'preview.invalid',authorization:'x'}).status,404);
  assert.equal(hit(gateway({env:{VERCEL_ENV:'production'}}),health,{host}).status,404);
});

import {createForegroundVercelServer} from '../preview-ctrader-host/read-data/foreground-vercel.mjs';
import {WebSocket} from 'ws';
test('closed quote server distinguishes HTTP transport from authorized streaming',async t=>{
  const server=createForegroundVercelServer({previewProbeHost:'preview.invalid'});
  await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));
  t.after(()=>server.close());
  const address='127.0.0.1:'+server.address().port;
  const path='/v1/owner-read/quotes';
  const {get}=await import('node:http');
  function status(host){
    return new Promise((resolve,reject)=>get('http://'+address+path,{headers:{host}},
      r=>{r.resume();resolve(r.statusCode);}).on('error',reject));
  }
  assert.equal(await status('preview.invalid'),426);
  assert.equal(await status(host),404);
  const code=await new Promise((resolve,reject)=>{
    const ws=new WebSocket('ws://'+address+path+'?symbol=7',{headers:{host:'preview.invalid'},handshakeTimeout:2000});
    ws.once('open',()=>{ws.terminate();reject(Error('admitted'));});
    ws.once('unexpected-response',(req,res)=>{res.resume();resolve(res.statusCode);});
    ws.once('error',reject);
  });
  assert.equal(code,404);
});

import {checkLease} from './vault-check.mjs';
test('Preview self-check uses isolated leases only on target project',async()=>{
  const env={VERCEL_ENV:'preview',VERCEL_PROJECT_ID:'prj_5IwFEeLP9unCEBYWaKXcFvaGfbgm',
    TL_EP39_PREVIEW_B_VAULT_KEY_B64:Buffer.alloc(32,2).toString('base64')};
  assert.equal(await checkLease(env),true);
  assert.equal(await checkLease({...env,VERCEL_ENV:'production'}),false);
  assert.equal(await checkLease({...env,VERCEL_PROJECT_ID:'other'}),false);
  assert.equal(await checkLease({...env,TL_EP39_PREVIEW_B_VAULT_KEY_B64:'invalid'}),false);
});

import {probeReadScope} from './vault-check.mjs';
test('only a scoped GET plus explicit ACL rejection proves negative read boundary',async()=>{
  const env={VERCEL_ENV:'preview',VERCEL_PROJECT_ID:'prj_5IwFEeLP9unCEBYWaKXcFvaGfbgm',
    TL_EP39_PREVIEW_B_REDIS_TOKEN:'fixture-only-not-real',TL_EP39_PREVIEW_B_STORAGE:'shared-restricted',
    TL_EP39_PREVIEW_B_REDIS_URL:'https://fixture.upstash.io'};
  for(const [reply,status,expected] of [[{error:'NOPERM key'},403,'get_scope_verified'],
      [{result:null},200,'scope_too_broad'],[{error:'unauthorized'},401,'denial_unconfirmed'],
      [{result:null,error:'NOPERM'},200,'denial_unconfirmed'],[{error:'NOPERM'},500,'denial_unconfirmed']]){
    const calls=[];
    const actual=await probeReadScope(env,async(url,o)=>{
      calls.push(JSON.parse(o.body));
      return calls.length===1?Response.json({result:null}):Response.json(reply,{status});
    });
    assert.equal(actual,expected);
    assert.deepEqual(calls.map(c=>c[0]),Array(expected==='get_scope_verified'?4:2).fill('GET'));
    assert.match(calls[0][1],/^tl-preview:ep39-b:demo-view-vault:[\w-]{43}$/);
    assert.equal(calls[1][1],calls[0][1].replace('ep39-b:',''));
  }
  let calls=0;
  for(const bad of [{VERCEL_ENV:'production'},{KV_REST_API_TOKEN:'present'},{UPSTASH_REDIS_REST_TOKEN:'present'},
      {TL_EP39_PREVIEW_B_REDIS_URL:'https://fixture.upstash.io.example.org'}]){
    await probeReadScope({...env,...bad},()=>{calls++;});
  }
  assert.equal(calls,0);
});

import {trustedAdmission} from '../preview-ctrader-host/vercel/trusted-admission.mjs';
test('unresolved inventory, revoked and unavailable authority cannot qualify or reserve',async()=>{
  const installation='i'.repeat(43);
  assert.throws(()=>trustedAdmission({installation}),/authority_required/);
  for(const raw of [null,'{',JSON.stringify({installation,inventory:'unknown'}),JSON.stringify({authorization:'pending'})]){
    let writes=0;
    const admission=trustedAdmission({installation,authority:{read:async()=>raw,compareAndSet:()=>{writes++;}}});
    assert.equal(await admission.isQualified(),false);
    assert.equal(await admission.reserveNewAuthorization(installation),null);
    assert.equal(writes,0);
  }
});
test('sibling namespace leaks and ambiguous second reads cannot pass',async()=>{
  const env={VERCEL_ENV:'preview',VERCEL_PROJECT_ID:'prj_5IwFEeLP9unCEBYWaKXcFvaGfbgm',
    TL_EP39_PREVIEW_B_REDIS_TOKEN:'fixture-only-not-real',TL_EP39_PREVIEW_B_STORAGE:'shared-restricted',
    TL_EP39_PREVIEW_B_REDIS_URL:'https://fixture.upstash.io'};
  for(const ambiguous of [true,false]){
    let calls=0;
    assert.equal(await probeReadScope(env,async()=>{
      if(++calls===2)return Response.json({error:'NOPERM'});
      if(calls===3&&ambiguous)throw Error();
      return Response.json({result:null});
    }),ambiguous?'denial_unconfirmed':'scope_too_broad');
  }
});

test('no implicit Redis partition, even with valid transport settings',async()=>{
  const {createRedisVaultStore}=await import('../preview-ctrader-host/read-data/read-lease.mjs');
  assert.throws(()=>createRedisVaultStore({origin:'https://fixture.upstash.io',token:'fixture-only-not-real'}),/vault_partition/);
});
