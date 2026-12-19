import assert from 'node:assert/strict';
import test from 'node:test';
import {X509Certificate} from 'node:crypto';
import {execFileSync} from 'node:child_process';
import {mkdtempSync, readFileSync, rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import staging, {createReadonlyPreview} from './readonly.mjs';

async function query(url, serve=staging, headers={}, method='GET') {
  const state = {};
  await serve({url, method, headers},{
    writeHead(status,headers) { Object.assign(state,{status,headers}); },
    end(body) {state.json = JSON.parse(body);}
  });
  return state;
}

test('isolated public staging handles platform rewrites without enabling accounts', async () => {
  for(const url of [
    '/auth/ctrader/preview34/readiness',
    '/auth/ctrader/preview34/readiness?__tl=ready',
    '/api/readonly?__tl=ready',
  ]) {
    const res = await query(url);
    assert.equal(res.status,200);
    assert.deepEqual(res.json,{protocol:'tradelab.preview34.ctrader.v1',
      enabled:false,scope:'accounts',readOnly:true});
    assert.equal(res.headers['Cache-Control'],'no-store');
  }
  const paths = ['/v1/accounts','/v1/symbols','/v1/candles','/.well-known/assetlinks.json',
    '/auth/ctrader/preview34/start','/auth/ctrader/preview34/callback','/api/readonly?__tl=trade'];
  for(const path of paths) assert.equal((await query(path)).status,404);
  assert.equal((await query('/auth/ctrader/preview34/readiness?__tl=ready&__tl=ready')).status,400);
});

function leaf(subject) {
  const dir = mkdtempSync(join(tmpdir(), 'tl-assetlinks-test-'));
  try {
    const file = join(dir, 'leaf.der');
    execFileSync('openssl', ['req','-x509','-newkey','rsa:2048','-nodes',
      '-keyout',join(dir,'key'),'-out',file,'-outform','DER','-days','1',
      '-subj',subject,'-addext','basicConstraints=critical,CA:FALSE'], {stdio:'ignore'});
    return readFileSync(file);
  } finally {
    rmSync(dir, {recursive:true, force:true});
  }
}

test('staging serves only verified exact-host leaf associations without OAuth', async () => {
  const der = leaf('/CN=TradeLab Integration Test Only');
  const cert = new X509Certificate(der);
  const now = Date.parse(cert.validFrom)+1000;
  const env = {
    VERCEL_ENV:'production',
    PREVIEW_CTRADER_STAGE_LINKS_SIGNER_VERIFIED:'true',
    PREVIEW_CTRADER_STAGE_LINKS_CERT_DER_B64:der.toString('base64'),
  };
  const host = {host:'tradelab-ctrader-preview-ro.vercel.app'};
  const link = '/.well-known/assetlinks.json';
  const serve = createReadonlyPreview(env, () => now);
  for (const url of [link, '/api/readonly?__tl=links']) {
    const reply = await query(url,serve,host);
    assert.equal(reply.status,200);
    assert.equal(reply.headers.Location,undefined);
    assert.deepEqual(reply.json,[{relation:['delegate_permission/common.handle_all_urls'],target:{
      namespace:'android_app',package_name:'com.tradelab.integratedpreview.ctrader',
      sha256_cert_fingerprints:[cert.fingerprint256]}}]);
  }
  for(const url of ['/auth/ctrader/preview34/start','/auth/ctrader/preview34/callback','/v1/accounts']) {
    assert.equal((await query(url,serve,host)).status,404);
  }
  assert.equal((await query('/auth/ctrader/preview34/readiness',serve,host)).json.enabled,false);
  assert.equal((await query(link,serve,{'x-forwarded-host':host.host})).status,404);
  assert.equal((await query(link,serve,{host:'alternate.vercel.app'})).status,404);
  assert.equal((await query(link,serve,host,'POST')).status,404);
  assert.equal((await query(link+'?__tl=links&__tl=links',serve,host)).status,404);
  for (const options of [
    {...env, VERCEL_ENV:'preview'},
    {...env, PREVIEW_CTRADER_STAGE_LINKS_SIGNER_VERIFIED:'false'},
    {...env, PREVIEW_CTRADER_STAGE_LINKS_CERT_DER_B64:'bad='},
    {...env, PREVIEW_CTRADER_STAGE_LINKS_CERT_DER_B64:leaf('/CN=Android Debug').toString('base64')},
  ]) {
    assert.equal((await query(link,createReadonlyPreview(options,()=>now),host)).status,404);
  }
  for(const outside of [Date.parse(cert.validFrom)-1,Date.parse(cert.validTo),NaN]) {
    assert.equal((await query(link,createReadonlyPreview(env,()=>outside),host)).status,404);
  }
});
