import assert from 'node:assert/strict';
import test from 'node:test';
import {qualifyOwnerPublic} from './qualify-owner-public.mjs';

const host='https://tradelab-ctrader-preview-ro.vercel.app';
const protocol={enabled:true,protocol:'tradelab.ctrader.owner-connect.v1',
  scope:'accounts',ownerVerification:'passkey_uv_required',demoOnly:true};
const asset=[{relation:['delegate_permission/common.handle_all_urls'],target:{namespace:'android_app',
  package_name:'com.tradelab.integratedpreview.ctrader',
  sha256_cert_fingerprints:['7C:BC:A4:27:E3:0F:20:9D:05:BD:20:D1:B1:FF:A5:AB:47:5C:2F:CF:68:66:59:6E:B4:40:E2:11:0A:9D:44:68']}}];
const noStore={'cache-control':'no-store'};
const denied=()=>new Response(null,{status:404,headers:noStore});
const ok=(value)=>Response.json(value,{headers:noStore});

function routes(custom={}){
  const requests=[];
  return {requests,fetcher:async(url,options)=>{
    const parsed=new URL(url);
    assert.equal(parsed.origin,host);
    assert.equal(parsed.search,'');
    assert.equal(parsed.hash,'');
    assert.equal(options.method,'GET');
    assert.equal(options.credentials,'omit');
    assert.equal(options.redirect,'manual');
    assert.equal(options.headers,undefined);
    assert.equal(options.body,undefined);
    requests.push(parsed.pathname);
    const name=parsed.pathname.split('/').at(-1);
    if(custom[name])return custom[name]();
    switch(name){
      case 'assetlinks.json': return ok(asset);
      case 'readiness': return ok(protocol);
      case 'owner-connect': case 'callback': return denied();
      case 'ctrader-return': return new Response('TradeLab',{headers:{...noStore,'content-type':'text/html',
        'content-security-policy':"default-src 'none'; frame-ancestors 'none'"}});
      default: throw Error('unknown test route');
    }
  }};
}

test('checks five exact non-authenticating routes and never claims provider qualification',async()=>{
  const {requests,fetcher}=routes();
  const receipt=await qualifyOwnerPublic({fetcher});
  assert.equal(requests.length,5);
  assert.equal(receipt.boundaryReady,true);
  assert.equal(receipt.ownerOAuthQualified,false);
  assert.equal(receipt.checks.page.outcome,'application_denied');
  assert.equal(receipt.checks.callback.outcome,'application_denied');
});
test('separates missing Vercel routes from app refusal and unrecognized 404 responses',async()=>{
  const {fetcher}=routes({
    readiness:()=>new Response(null,{status:404,headers:{'x-vercel-error':'NOT_FOUND'}}),
    'owner-connect':()=>new Response('The page could not be found\n\nNOT_FOUND\n',{status:404}),
    callback:()=>new Response('unexpected secret',{status:404})
  });
  const receipt=await qualifyOwnerPublic({fetcher});
  assert.equal(receipt.boundaryReady,false);
  assert.equal(receipt.checks.readiness.outcome,'hosting_route_missing');
  assert.equal(receipt.checks.page.outcome,'hosting_route_missing');
  assert.equal(receipt.checks.callback.outcome,'not_found_unclassified');
  assert.doesNotMatch(JSON.stringify(receipt),/unexpected secret/);
});
test('rejects wrong scopes, wrong signer, redirects, public page success, and credentials',async()=>{
  const {fetcher}=routes({
    'assetlinks.json':()=>ok([{...asset[0],target:{...asset[0].target,sha256_cert_fingerprints:['bad']}}]),
    readiness:()=>ok({...protocol,scope:'trading'}),
    'owner-connect':()=>new Response('owner page'),
    callback:()=>Response.redirect('https://id.ctrader.com/'),
    'ctrader-return':()=>new Response('TradeLab',{headers:{'set-cookie':'fake=sensitive'}}),
  });
  const receipt=await qualifyOwnerPublic({fetcher});
  assert.equal(receipt.boundaryReady,false);
  assert.deepEqual(Object.values(receipt.checks).map(row=>row.outcome),
    ['association_mismatch','contract_mismatch','unsafe_public_response','unexpected_redirect','unsafe_public_response']);
  assert.doesNotMatch(JSON.stringify(receipt),/sensitive/);
});
test('fails closed for oversized readiness and refuses to treat platform login as broker readiness',async()=>{
  const {fetcher}=routes({readiness:()=>new Response('x'.repeat(8200)),
    'owner-connect':()=>new Response('sign in',{status:401})});
  const receipt=await qualifyOwnerPublic({fetcher});
  assert.equal(receipt.boundaryReady,false);
  assert.equal(receipt.checks.readiness.outcome,'unavailable');
  assert.equal(receipt.checks.page.outcome,'hosting_access_blocked');
});
