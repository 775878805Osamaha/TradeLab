import assert from 'node:assert/strict';
import {createServer,request} from 'node:http';
import {execFileSync} from 'node:child_process';
import {cpSync,existsSync,mkdirSync,mkdtempSync,readFileSync,readdirSync,rmSync,symlinkSync,writeFileSync} from 'node:fs';
import {join} from 'node:path';
import {tmpdir} from 'node:os';
import {fileURLToPath,pathToFileURL} from 'node:url';
import test from 'node:test';
import {createOwnerDeploymentHandler,deploymentPaths} from './owner-entry.mjs';
import {createOwnerDeploymentRuntime} from './owner-runtime.mjs';
import {assertAuditedOwnerPaths,packageOwnerVercel,verifiedOwnerSource,verifiedWsRuntime} from '../../scripts/package-owner-vercel.mjs';

const host='tradelab-ctrader-preview-ro.vercel.app',auth='/auth/ctrader/preview34';
const links='/.well-known/assetlinks.json';
async function witness(handler,run){
  const server=createServer(handler);
  await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));
  try{
    await run((path,{method='GET',headers={host},body}={})=>new Promise((resolve,reject)=>{
      const req=request({host:'127.0.0.1',port:server.address().port,method,path,headers},res=>{
        const chunks=[];res.on('data',c=>chunks.push(c));
        res.on('end',()=>resolve({status:res.statusCode,headers:res.headers,body:Buffer.concat(chunks).toString()}));
      }).on('error',reject);
      req.end(body);
    }));
  }finally{await new Promise(resolve=>server.close(resolve));}
}
function certEnv(dir){
  const der=join(dir,'cert.der');
  execFileSync('openssl',['req','-x509','-newkey','rsa:2048','-nodes',
    '-keyout',join(dir,'test.key'),'-out',der,'-outform','DER','-days','1',
    '-subj','/CN=TradeLab Fixture Only','-addext','basicConstraints=critical,CA:FALSE'],{stdio:'ignore'});
  return {VERCEL_ENV:'production',PREVIEW_CTRADER_STAGE_LINKS_SIGNER_VERIFIED:'true',
    PREVIEW_CTRADER_STAGE_LINKS_CERT_DER_B64:readFileSync(der,'base64')};
}
test('unreviewed owner endpoints and incomplete route inventories fail closed',()=>{
  const pinned=[...deploymentPaths];
  assert.equal(pinned.length,12);
  assert.doesNotThrow(()=>assertAuditedOwnerPaths(pinned));
  assert.doesNotThrow(()=>assertAuditedOwnerPaths([...pinned].reverse()));
  const future=auth+'/owner-connect';
  for(const drift of [[...pinned,future],pinned.slice(1),[pinned[1],...pinned.slice(1)],
                      [future,...pinned.slice(1)]]){
    assert.throws(()=>assertAuditedOwnerPaths(drift),/owner_public_route_inventory_mismatch/);
  }
});
test('synthetic deployed boundary keeps the unfinished owner-connect flow closed',async()=>{
  const base=auth+'/owner-connect';
  let loads=0;
  const env={VERCEL_ENV:'production',PREVIEW_CTRADER_OWNER_DATA_ENABLED:'true'};
  const handler=createOwnerDeploymentHandler({env,loadRuntime(){
    loads++;
    throw Error('unexpected fixture runtime');
  }});
  await witness(handler,async get=>{
    for(const [method,path] of [
      ['GET',base],['GET',base+'/readiness'],['HEAD',base+'/readiness'],
      ['POST',base+'/options'],['POST',base+'/verify'],
      ['GET',base+'/readiness?__tl=callback'],['POST',base+'/options?__tl=owner-connect'],
    ]){
      const res=await get(path,{method,headers:{host,origin:'https://'+host,'sec-fetch-site':'same-origin'}});
      assert.equal(res.status,404);
      assert.equal(res.headers['cache-control'],'no-store');
      assert.equal(res.headers.location,undefined);
      assert.equal(res.headers['set-cookie'],undefined);
      assert.equal(res.body,'');
    }
  });
  assert.equal(loads,0);
});
test('candidate directory exposes only exact paths, not operator URLs or a rewrite alias',async()=>{
  const dir=mkdtempSync(join(tmpdir(),'tl-owner-build-'));
  try{
    const out=join(dir,'output');
    packageOwnerVercel(out);
    assert.throws(()=>packageOwnerVercel(out),{code:'EEXIST'});
    assert.deepEqual(JSON.parse(readFileSync(join(out,'config.json'),'utf8')),
      {version:3,routes:[{handle:'filesystem'}]});
    const mounts=readdirSync(join(out,'functions'),{recursive:true})
      .filter(s=>s.endsWith('.func')).map(s=>'/'+s.slice(0,-5)).sort();
    assert.deepEqual(mounts,[...deploymentPaths].sort());
    for(const mount of mounts){
      const dir=join(out,'functions',mount.slice(1)+'.func');
      for(const forbidden of [
        'preview-ctrader-host/read-data/owner-passkey-proof.mjs',
        'preview-ctrader-host/read-data/owner-passkey-redis.mjs',
        'node_modules/@simplewebauthn',
        'scripts/owner-operator.mjs',
        'scripts/owner-passkey-enroll.mjs',
        'scripts/owner-passkey-enroll-store.mjs',
        'scripts/owner-passkey-custody.mjs',
        'scripts/owner-connect-fixture.mjs',
        'scripts/owner-connect-browser-fixture.mjs',
        'scripts/qualify-owner-redis.mjs',
      ])assert.equal(existsSync(join(dir,forbidden)),false,forbidden);
      const vc=JSON.parse(readFileSync(join(dir,'.vc-config.json'),'utf8'));
      const serve=(await import(pathToFileURL(join(dir,vc.handler)).href)).default;
      assert.equal(typeof serve,'function');
    }
  }finally{rmSync(dir,{recursive:true,force:true});}
});
test('source snapshot preserves bounded regular bytes and excludes links',()=>{
  const root=mkdtempSync(join(tmpdir(),'tl-owner-source-'));
  try{
    mkdirSync(join(root,'real'));
    const valid=join(root,'real','handler.mjs');
    const expected=Buffer.from('export default () => 204;\n');
    writeFileSync(valid,expected);
    assert.deepEqual(verifiedOwnerSource(root,'real/handler.mjs'),expected);
    symlinkSync(valid,join(root,'alias.mjs'));
    symlinkSync(join(root,'real'),join(root,'linked'));
    writeFileSync(join(root,'empty.mjs'),'');
    writeFileSync(join(root,'large.mjs'),Buffer.alloc(1048577,1));
    for(const blocked of ['alias.mjs','linked/handler.mjs','../handler.mjs',
                           valid,'real//handler.mjs','real','empty.mjs','large.mjs']){
      assert.throws(()=>verifiedOwnerSource(root,blocked),/owner_source_inventory_mismatch/);
    }
    const snapshot=verifiedOwnerSource(root,'real/handler.mjs');
    writeFileSync(valid,'updated');
    assert.deepEqual(snapshot,expected);
  }finally{rmSync(root,{recursive:true,force:true});}
});
test('candidate verifies installed dependency bytes and omits stray files',()=>{
  const dir=mkdtempSync(join(tmpdir(),'tl-owner-dependency-'));
  try{
    const ws=join(dir,'ws');
    cpSync(fileURLToPath(new URL('../../node_modules/ws/',import.meta.url)),ws,{recursive:true});
    writeFileSync(join(ws,'unrelated.fixture'),'outside the dependency inventory');
    const paths=verifiedWsRuntime(ws).map(([path])=>path);
    assert.ok(paths.includes('wrapper.mjs'));
    assert.ok(!paths.includes('unrelated.fixture'));
    assert.ok(!paths.includes('README.md'));
    const index=join(ws,'index.js');
    const original=readFileSync(index);
    writeFileSync(index,'altered fixture bytes');
    assert.throws(()=>verifiedWsRuntime(ws),/ws_release_inventory_mismatch/);
    const elsewhere=join(dir,'identical-original.js');
    writeFileSync(elsewhere,original);
    rmSync(index);
    symlinkSync(elsewhere,index);
    assert.throws(()=>verifiedWsRuntime(ws),/ws_release_inventory_mismatch/);
  }finally{rmSync(dir,{recursive:true,force:true});}
});
test('exact original host and path, preserved state and cookie, unchanged certificate with no enablement',async()=>{
  const dir=mkdtempSync(join(tmpdir(),'tl-owner-edge-'));
  try{
    const env=certEnv(dir);
    const requests=[];
    const observe=async req=>{
      requests.push([req.method,req.url,req.headers.get('cookie'),await req.text()]);
      return new Response(null,{status:303,headers:{'Set-Cookie':'fixture=; Secure; HttpOnly','Location':'https://'+host+'/tradelab-preview34/ctrader-return#data_ticket=fixture'}});
    };
    const runtime=Object.fromEntries(['startRequest','callbackRequest','redeemRequest','symbolsRequest',
      'ticketRequest','historyRequest','sessionRequest','sessionRevokeRequest','snapshotRequest'].map(name=>[name,observe]));
    await witness(createOwnerDeploymentHandler({env,loadRuntime:()=>runtime}),async get=>{
      for(const path of ['/api/readonly?__tl=callback','/v1/owner-read/retire','/v1/owner-read/quotes',
        '/auth/ctrader/preview34/x/../callback?state=fixture','/auth/ctrader/preview34/callback/']){
        assert.equal((await get(path)).status,404);
      }
      assert.equal((await get(auth+'/callback',{headers:{host:'candidate.vercel.app','x-forwarded-host':host}})).status,404);
      assert.equal((await get(links)).status,200);
      assert.equal((await get(links)).headers.location,undefined);
      assert.equal((await get(links+'?__tl=links')).status,404);
      assert.equal(requests.length,0);
      const base=auth+'/callback?state=fixture&code=a%2Bb';
      const out=await get(base,{headers:{host,cookie:'fixture-cookie'}});
      assert.equal(out.status,303);
      assert.deepEqual(out.headers['set-cookie'],['fixture=; Secure; HttpOnly']);
      assert.equal(out.headers['cache-control'],'no-store');
      assert.deepEqual(requests,[['GET','https://'+host+base,'fixture-cookie','']]);
      const post=await get(auth+'/data-redeem',{method:'POST',
        headers:{host,'content-type':'application/json','content-length':'2'},body:'{}'});
      assert.equal(post.status,303);
      assert.deepEqual(requests[1],['POST','https://'+host+auth+'/data-redeem',null,'{}']);
      const fallback=await get('/tradelab-preview34/ctrader-return');
      assert.equal(fallback.status,200);
      assert.ok(!fallback.body.includes('data_ticket'));
    });
    await witness(createOwnerDeploymentHandler({env}),async get=>{
      assert.equal((await get(links)).status,200);
      assert.equal((await get(auth+'/callback?state=fixture&code=a')).status,404);
      assert.equal((await get(auth+'/data-start')).status,404);
    });
    assert.equal(createOwnerDeploymentRuntime({...env,PREVIEW_CTRADER_OWNER_DATA_ENABLED:'true'}),null);
  }finally{rmSync(dir,{recursive:true,force:true});}
});
