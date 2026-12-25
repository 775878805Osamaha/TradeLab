import {test} from 'node:test';
import assert from 'node:assert/strict';
import {randomBytes,createHash} from 'node:crypto';
import {createEp40Enrollment} from './ep40-enrollment.mjs';

const origin='https://tradelab-ctrader-preview-ro.vercel.app',base=origin+'/auth/ctrader/ep40/enroll';
const opaque=()=>randomBytes(32).toString('base64url');
const digest=t=>createHash('sha256').update(t).digest('base64url');
const cookie='synthetic=private';
function fixture(){
  const pair=opaque(),sessionId=opaque(),operator={},events=[];
  const pin={owner:'fixture',account:7,installation:opaque(),authorizationEpoch:opaque(),
    release:'a'.repeat(40),demo:true,permission:'SCOPE_VIEW'};
  let clock=Date.now();
  const subject={...pin,operator,sessionId,pairDigest:digest(pair),intent:'first_enrollment',
    inventoryVerified:true,demoVerified:true,installationVerified:true,ownerVerified:true,
    appChallenge:opaque(),leaseVersion:opaque(),expires:clock+120000};
  const slot={...pin,state:'initial_reserved',browserDigest:digest(sessionId),expires:clock+120000};
  const ports={sessionId,authority:pin,stageCommand:async()=>{},acceptBegin:async()=>true,
    authenticate:async()=>({...subject}),
    custody:{registrationReservation:async who=>who===operator?slot:null}};
  const device={async registration(id,owner){
    assert.equal(id,pair);
    return async req=>{
      const a=await owner.authenticate(req,req.signal);
      assert.equal(a.operator,operator);
      assert.equal(req.headers.has('cookie'),false);
      events.push([req.url,await req.json()]);
      return Response.json(req.url.endsWith('/prove')?true:{handle:opaque(),options:{challenge:opaque()}});
    };
  }};
  const config={enabled:true,device,now:()=>clock,resolveOwner:async meta=>{
    assert.equal(meta.body,null);
    assert.deepEqual([...meta.headers],[['cookie',cookie]]);
    return ports;
  }};
  const http=createEp40Enrollment(config);
  const page=(extra={},path=base)=>http(new Request(path,{headers:{cookie,'sec-fetch-site':'none',
    'sec-fetch-mode':'navigate','sec-fetch-dest':'document',...extra}}));
  const post=(step,payload={pair,body:{}},extra={})=>http(new Request(base+'/'+step,{method:'POST',
    headers:{cookie,origin,'sec-fetch-site':'same-origin','content-type':'application/json',...extra},
    body:JSON.stringify(payload)}));
  return {config,pair,ports,post,page,subject,slot,events,advance:ms=>clock+=ms};
}

test('disabled by default, authenticated navigation only, no embedded secrets, nonce CSP and bilingual text',async()=>{
  const f=fixture();
  assert.equal((await createEp40Enrollment()(new Request(base))).status,404);
  assert.throws(()=>createEp40Enrollment({enabled:true}));
  const ar=await f.page(),en=await f.page({'accept-language':'en-US'});
  const a=await ar.text(),b=await en.text();
  assert.equal(ar.status,200);
  assert.equal(ar.headers.get('cache-control'),'no-store');
  assert.equal(ar.headers.get('referrer-policy'),'no-referrer');
  assert.match(a,/lang="ar" dir="rtl"/);
  assert.match(b,/lang="en" dir="ltr"/);
  const csp=ar.headers.get('content-security-policy'),nonce=csp.match(/script-src 'nonce-([\w+/]+)'/)[1];
  assert.ok(a.includes('<script type="module" nonce="'+nonce+'">'));
  assert.ok(!b.includes(nonce));
  assert.match(csp,/frame-ancestors 'none'/);
  assert.doesNotMatch(csp,/unsafe-/);
  for(const value of [f.pair,f.subject.sessionId,f.subject.pairDigest,cookie])assert.ok(!a.includes(value));
  for(const r of [await f.page({'sec-fetch-dest':'iframe'}),await f.page({'sec-fetch-site':'cross-site'}),
      await f.page({cookie:''}),await f.page({},base+'?handle='+f.pair)])
    assert.equal(r.status,404);
});

test('pair handle stays outside the authenticated browser metadata and registrar payload',async()=>{
  const f=fixture();
  const body={handle:opaque(),response:{fixture:true}};
  for(const step of ['begin','register','prove']){
    const value=step==='begin'?{}:body;
    const result=await f.post(step,{pair:f.pair,body:value});
    assert.equal(result.status,200);
    if(step==='prove')assert.equal(await result.json(),true);
    assert.deepEqual(f.events.at(-1),[origin+'/auth/ctrader/preview34/private-registration/'+step,value]);
  }
});

test('wrong owner session, altered pairing, changed vault generation and stale custody stop before the registrar',async()=>{
  const f=fixture();
  for(const r of [await f.post('begin',{pair:opaque(),body:{}}),await f.post('begin',{}),
    await f.post('begin',{pair:f.pair,body:{},owner:'other'}),await f.post('begin',undefined,{origin:'null'}),
    await f.post('begin',undefined,{'sec-fetch-site':'cross-site'}),await f.post('begin?other'),
    await f.post('register',{pair:f.pair,body:{x:'x'.repeat(17000)}}),
    await f.post('prove',undefined,{authorization:'forbidden'})])assert.equal(r.status,404);
  for(const change of [{ownerVerified:false},{demoVerified:false},{inventoryVerified:false},
    {installationVerified:false},{intent:'other'},{sessionId:opaque()},{permission:'SCOPE_TRADE'}]){
    const g=fixture();
    Object.assign(g.subject,change);
    assert.equal((await g.post('begin')).status,404);
  }
  f.ports.authenticate=async()=>({...f.subject,leaseVersion:opaque()});
  assert.equal((await f.post('begin')).status,404);
  f.slot.browserDigest=opaque();
  assert.equal((await f.page()).status,404);
  assert.equal(f.events.length,0);
  const expired=fixture();
  expired.advance(120000);
  assert.equal((await expired.page()).status,404);
});
