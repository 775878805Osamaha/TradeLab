import {test} from 'node:test';
import assert from 'node:assert/strict';
import {randomBytes,createHash} from 'node:crypto';
import {makeOwnerCheck} from './owner-check.mjs';
const host='tradelab-ctrader-preview-ro.vercel.app';
const invite=randomBytes(32).toString('base64url');
const digest=createHash('sha256').update(invite).digest('base64url');
function fixture(scope='accounts'){
 const claimed=new Set(),calls=[];
 const handler=makeOwnerCheck({config:{client:'test_me',secret:'fixture-not-real',until:Date.now()+450000,invite:digest},
 claimOnce:async(t,k)=>{const m=t+k;if(claimed.has(m))return false;claimed.add(m);return true;},
 exchange:async(a)=>{calls.push(a);return {scope};}});
 async function req(mode,params='',{method='GET',headers={},body=''}={}){
   const r={url:(mode==='owner'?'/auth/ctrader/preview34/owner-check':'/auth/ctrader/preview34/callback')+(params?'?'+params.slice(1):''),method,headers:{host,...headers},async *[Symbol.asyncIterator](){if(body)yield Buffer.from(body);}};
   const result={};await handler(r,{writeHead(c,h){result.status=c;result.headers=h},end(b){result.body=b}},mode);return result;
 }
 const start=(code=invite)=>req('owner','',{method:'POST',headers:{origin:'https://'+host,'content-type':'application/x-www-form-urlencoded'},body:'invite='+code});
 return {req,start,calls};
}
test('private invitation, exact state and one exchange',async()=>{
 const f=fixture();
 assert.equal((await f.start('wrong')).status,404);
 assert.equal((await f.req('callback','&state=no&code=x')).status,404);
 const a=await f.start();assert.equal(a.status,303);
 assert.equal((await f.start()).status,409);
 const location=new URL(a.headers.Location);
 assert.equal(location.origin,'https://id.ctrader.com');
 assert.equal(location.searchParams.get('scope'),'accounts');
 const state=location.searchParams.get('state');const headers={cookie:a.headers['Set-Cookie'].split(';')[0]};
 for(const q of ['&code=x','&state=wrong&code=x','&state='+state+'&state='+state+'&code=x'])
  assert.equal((await f.req('callback',q,{headers})).body,'state_rejected');
 assert.equal(f.calls.length,0);
 assert.equal((await f.req('callback','&state='+state+'&code=x',{headers})).body,'state_matched__scope_view_verified');
 assert.equal((await f.req('callback','&state='+state+'&code=x',{headers})).body,'replay_rejected');
 assert.equal(f.calls.length,1);
});
test('trade never qualifies',async()=>{
 const f=fixture('trading'),a=await f.start(),state=new URL(a.headers.Location).searchParams.get('state');
 assert.equal((await f.req('callback','&state='+state+'&code=x',{headers:{cookie:a.headers['Set-Cookie'].split(';')[0]}})).body,'view_not_attested');
});
