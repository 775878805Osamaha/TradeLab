import {test} from 'node:test';
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {createOwnerDataRedeem} from './owner-data-http.mjs';
import {createOwnerHandoff} from './owner-data-handoff.mjs';

const path='https://tradelab-ctrader-preview-ro.vercel.app/auth/ctrader/preview34/data-redeem';
const request=(body,options={})=>new Request(options.url??path,{
  method:'POST',body,headers:{'content-type':'application/json',...options.headers},
});
const proof='A'.repeat(43),credential='app.explicit.readOnly',expiresUtcMs=2000;
const appChallenge=createHash('sha256').update(proof,'ascii').digest('base64url');
async function setup(){
  const rows=new Map();
  const store={putOnce:(id,raw)=>!rows.has(id)&&!!rows.set(id,raw),
    read:id=>rows.get(id),consume:(id,raw)=>rows.get(id)===raw&&rows.delete(id)};
  const delivery=createOwnerHandoff({store,encryptionKey:Buffer.alloc(32,1),now:()=>1000});
  const url=new URL(await delivery.publish({credential,expiresUtcMs,appChallenge}));
  const ticket=url.hash.slice('#data_ticket='.length);
  let active=true;
  const handle=createOwnerDataRedeem({enabled:true,delivery,now:()=>1000,
    authorizeSession:value=>active&&value===credential?{account:17,expires:expiresUtcMs}:null});
  return {handle,body:JSON.stringify({ticket,verifier:proof}),ticket,revoke:()=>{active=false;}};
}

test('native app exchanges a bound one-use handoff, with no cached response',async()=>{
  const {handle,body,ticket}=await setup();
  const wrong=await handle(request(JSON.stringify({ticket,verifier:'B'.repeat(43)})));
  assert.equal(wrong.status,404);
  const results=await Promise.all([handle(request(body)),handle(request(body))]);
  assert.deepEqual(results.map(x=>x.status).sort(),[200,404]);
  const ok=results.find(x=>x.ok);
  assert.equal(ok.headers.get('cache-control'),'no-store');
  assert.equal(ok.headers.has('set-cookie'),false);
  assert.deepEqual(await ok.json(),{permission:'read_only',sessionToken:credential,expiresUtcMs,accountId:"17"});
});
test('disabled, browser cross-origin, query, legacy bearer, extra fields and oversized bodies fail closed',async()=>{
  const {handle,body}=await setup();
  const forbidden=[request(body,{url:path+'?ticket=x'}),request(body,{headers:{origin:'https://other.example'}}),
    request(body,{headers:{authorization:'Bearer legacy'}}),request(body,{headers:{cookie:'legacy=1'}}),
    request(body.slice(0,-1)+',"account":123}'),request('x'.repeat(257)),
    request(body,{headers:{'content-length':'1'}})];
  for(const r of forbidden)assert.equal((await handle(r)).status,404);
  assert.equal((await createOwnerDataRedeem()(request(body))).status,404);
  assert.equal((await handle(request(body))).status,200);
});
test('revocation after invitation but before exchange never returns app authority',async()=>{
  const {handle,body,revoke}=await setup();
  revoke();
  const denied=await handle(request(body));
  assert.equal(denied.status,404);
  assert.equal(await denied.text(),'');
  assert.equal((await handle(request(body))).status,404);
});
