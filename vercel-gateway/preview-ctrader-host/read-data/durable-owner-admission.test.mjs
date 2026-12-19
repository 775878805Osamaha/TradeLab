import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash,randomBytes} from 'node:crypto';
import {createDurableOwnerAdmission,composeDurableVercelOwnerData,composeOwnerDataBrowser} from './durable-owner-admission.mjs';

test('authenticated callback persists a DEMO binding across instances and logout retires it atomically',async()=>{
  const memory=new Map();let exchange=0,closed=false,time=100000;
  const fixture={owner:'owner-fixture',account:7,code:'offline-one-use-code',
    redirectUri:'https://tradelab-ctrader-preview-ro.vercel.app/auth/ctrader/preview34/callback',
    scope:'accounts',expires:120000};
  const market={
    exchangeAdmittedCode:async g=>{
      assert.equal(g.accountId,'7');assert.equal(g.scope,'accounts');exchange++;
      return {sessionId:'L'.repeat(43),expires:200000};
    },
    assertSessionActive:async lease=>{assert.equal(lease,'L'.repeat(43));if(closed)throw Error('revoked');},
    revokeSession:async()=>{closed=true;},
  };
  const opts={origin:'https://offline-test.upstash.io',redisToken:'fixture-test-redis-token',
    mobileKey:randomBytes(32),market,now:()=>time,
    authorizeCallback:async context=>context.verified?fixture:null,
    fetcher:async (_url,r)=>{
      assert.equal(r.redirect,'error');
      const q=JSON.parse(r.body);const [op,k]=q;let result;
      if(op==='SET'){
        if(memory.has(k))result=null;else{memory.set(k,q[2]);result='OK';}
      }else if(op==='GET'){result=memory.get(k)??null;}
      else if(op==='EVAL'){
        const [,script,n,a,b,v]=q;assert.equal(n,2);
        if(script.includes('PSETEX')){
          if(memory.has(a)||memory.has(b))result=0;
          else{memory.set(a,v);memory.set(b,v);result=1;}
        }else if(memory.get(a)===v){
          memory.delete(a);if(memory.get(b)===v)memory.delete(b);result=1;
        }else result=0;
      }else assert.fail(op);
      return {ok:true,json:async()=>({result})};
    }};
  const one=createDurableOwnerAdmission(opts),two=createDurableOwnerAdmission(opts);
  await assert.rejects(one.completeOwnerGrant({verified:false},{}),/callback_rejected/);
  const reply=await one.completeOwnerGrant({verified:true},{});
  assert.deepEqual(Object.keys(reply),['credential','expiresUtcMs']);
  assert.equal([...memory.keys()].some(k=>k.includes(reply.credential)),false);
  await assert.rejects(two.completeOwnerGrant({verified:true},{}),/callback_claimed/);
  assert.equal(exchange,1);
  assert.equal((await two.verifyMobileBinding(reply.credential,undefined,7)).lease,'L'.repeat(43));
  assert.equal(await two.verifyMobileBinding(reply.credential,undefined,8),null);
  const parts=reply.credential.split('.');
  parts[2]=(parts[2][0]==='A'?'B':'A')+parts[2].slice(1);
  assert.equal(await two.verifyMobileBinding(parts.join('.'),undefined,7),null);
  assert.equal((await two.findOwnerBinding('owner-fixture',7)).account,7);
  assert.equal(await two.findOwnerBinding('other-owner',7),null);
  time=200000;
  assert.equal(await two.verifyMobileBinding(reply.credential,undefined,7),null);
  time=150000;
  assert.equal(await two.revokeMobileSession(reply.credential),true);
  assert.equal(await one.findOwnerBinding('owner-fixture',7),null);
  assert.equal(await one.verifyMobileBinding(reply.credential,undefined,7),null);
  assert.equal(closed,true);
});

test('disabled composition installs no callback handler and never reads Redis',()=>{
  const stopped=composeDurableVercelOwnerData({fetcher:()=>assert.fail()});
  assert.equal(stopped.completeOwnerGrant,undefined);
  assert.equal(stopped.revokeMobileSession,undefined);
});

test('owner browser callback across runtimes establishes one DEMO grant and can hand it to the verified app',async()=>{
  const values=new Map();
  const now=()=>100000;
  let exchanged=0,retired=false;
  const market={
    async exchangeAdmittedCode({code,scope,accountId}){
      assert.equal(code,'provider-code');assert.equal(scope,'accounts');assert.equal(accountId,'42');
      exchanged++;
      return {sessionId:'L'.repeat(43),expires:180000};
    },
    async assertSessionActive(id){assert.equal(id,'L'.repeat(43));},
    async revokeSession(){retired=true;},
    async symbols(id){assert.equal(id,'L'.repeat(43));return [{id:19,name:'Example.demo',secret:'never serialize'}];},
    async firstFreshQuote(id,symbol,_signal,options){
      assert.equal(id,'L'.repeat(43));assert.deepEqual(options,{withFreshness:true});
      return {oldestSideUtcMs:now()-(symbol===19?750:2100),
        quote:{provider:'ctrader',symbol,timestamp:now(),bid:2,ask:2.5,spread:.5,secret:'never serialize'}};
    },
    stream(){assert.fail('unexpected stream');},
    details(){assert.fail('unexpected market metadata');},
  };
  const verifier='V'.repeat(43),challenge=createHash('sha256').update(verifier).digest('base64url');
  const opts={enabled:true,market,now,origin:'https://offline-test.upstash.io',
    redisToken:'fixture-test-redis-token',mobileKey:randomBytes(32),handoffKey:randomBytes(32),
    browser:{clientId:'46509_fixture',key:randomBytes(32)},
    async authorizeInvitationIssuer(ctx){
      if(ctx?.trusted!==true)return null;
      return {owner:'owner-fixture',account:42,demo:true,permission:'SCOPE_VIEW'};
    },
    async fetcher(_url,req){
      const [op,k,...args]=JSON.parse(req.body);
      let result;
      if(op==='SET'){
        result=values.has(k)?null:'OK';
        if(result)values.set(k,args[0]);
      }else if(op==='GET')result=values.get(k)??null;
      else if(op==='EVAL'&&args[0]===2&&k.includes('PSETEX')){
        const [,a,b,r]=args;
        result=values.has(a)||values.has(b)?0:1;
        if(result){values.set(a,r);values.set(b,r);}
      }else if(op==='EVAL'&&args[0]===2&&k.includes('DEL')){
        const [,a,b,r]=args;
        result=values.get(a)===r&&values.delete(a)?1:0;
        if(result&&values.get(b)===r)values.delete(b);
      }else if(op==='EVAL'&&args[0]===1&&k.includes('DEL')){
        const [,id,r]=args;
        result=values.get(id)===r&&values.delete(id)?1:0;
      }else assert.fail('unexpected Redis command');
      return {ok:true,json:async()=>({result})};
    },
  };
  const origin='https://tradelab-ctrader-preview-ro.vercel.app',prefix='/auth/ctrader/preview34';
  const first=composeOwnerDataBrowser(opts),second=composeOwnerDataBrowser(opts);
  assert.equal(await first.issueOwnerInvitation({trusted:false},{challenge}),null);
  const {invite}=await first.issueOwnerInvitation({trusted:true},{challenge});
  const startUri=origin+prefix+'/data-start';
  const body=JSON.stringify({challenge,invite});
  const start=headers=>new Request(startUri,{method:'POST',headers,body});
  const browserHeaders={'content-type':'application/json',origin,'sec-fetch-site':'same-origin'};
  const page=await second.startRequest(new Request(startUri));
  assert.equal(page.status,200);
  assert.match(page.headers.get('content-security-policy'),/frame-ancestors 'none'/);
  const html=await page.text();
  assert.ok(!html.includes(invite));
  assert.match(html,/history.replaceState/);
  assert.equal((await second.startRequest(start({...browserHeaders,origin:'https://other.invalid'}))).status,404);
  assert.equal((await second.startRequest(start({...browserHeaders,'sec-fetch-site':'cross-site'}))).status,404);
  const started=await second.startRequest(start(browserHeaders));
  assert.equal(started.status,200);
  assert.equal((await first.startRequest(start(browserHeaders))).status,404);
  const redirect=await started.json();
  const callback=new URL(origin+prefix+'/callback');
  callback.searchParams.set('code','provider-code');
  callback.searchParams.set('state',new URL(redirect.location).searchParams.get('state'));
  const request=new Request(callback,{headers:{cookie:started.headers.get('set-cookie').split(';')[0]}});
  const delivered=await second.callbackRequest(request);
  assert.equal(delivered.status,303);
  assert.equal((await first.callbackRequest(request)).status,404);
  assert.equal(exchanged,1);
  const ticket=new URL(delivered.headers.get('location')).hash.slice('#data_ticket='.length);
  const redeem=new Request(origin+prefix+'/data-redeem',{method:'POST',
    headers:{'content-type':'application/json'},body:JSON.stringify({ticket,verifier})});
  const success=await first.redeemRequest(redeem);
  assert.equal(success.status,200);
  const json=await success.json();
  assert.equal(json.permission,'read_only');
  assert.equal(json.expiresUtcMs,180000);
  assert.equal(json.accountId,'42');
  assert.equal(Object.keys(json).length,4);
  const symbols=(suffix='',headers={})=>new Request(origin+'/v1/owner-read/symbols'+suffix,
    {headers:{authorization:'Bearer '+json.sessionToken,...headers}});
  assert.equal((await second.symbolsRequest(symbols('?account=777'))).status,404);
  assert.equal((await second.symbolsRequest(symbols('',{cookie:'unexpected=x'}))).status,404);
  const catalog=await second.symbolsRequest(symbols());
  assert.equal(catalog.status,200);
  assert.equal(catalog.headers.get('cache-control'),'no-store');
  assert.deepEqual(await catalog.json(),{symbols:[{id:19,name:'Example.demo'}]});
  assert.equal(await second.retireOwnerSession({trusted:false}),false);
  const sessionPath=origin+'/v1/owner-read/session';
  const headers={authorization:'Bearer '+json.sessionToken};
  const view=()=>new Request(sessionPath,{headers});
  const revoke=(body='{}',extra={})=>new Request(sessionPath+'/revoke',{
    method:'POST',headers:{...headers,'content-type':'application/json',...extra},body,
  });
  const health=await second.sessionRequest(view());
  assert.equal(health.status,200);
  assert.deepEqual(await health.json(),{accountId:'42',expiresUtcMs:180000,
    permission:'read_only',demo:true});
  assert.equal((await first.sessionRevokeRequest(revoke('{"accountId":"777"}'))).status,404);
  assert.equal((await first.sessionRevokeRequest(revoke('{}',{cookie:'x=1'}))).status,404);
  assert.equal((await first.sessionRevokeRequest(revoke('{}',{authorization:'Bearer rejected.fake.token'}))).status,404);
  assert.equal((await second.sessionRequest(view())).status,200);
  const price=(symbol,tail='')=>new Request(origin+'/v1/owner-read/snapshot?symbol='+symbol+tail,{headers});
  assert.equal((await second.snapshotRequest(price(19,'&account=77'))).status,404);
  assert.equal((await second.snapshotRequest(price(20))).status,404,'rejects the stale oldest price side');
  const observed=await second.snapshotRequest(price(19));
  assert.equal(observed.status,200);
  assert.deepEqual(await observed.json(),{type:'quote',symbol:19,timestamp:now(),
    bid:2,ask:2.5,spread:.5,gapUnverified:true,expiresUtcMs:now()+1250});

  const ack=await first.sessionRevokeRequest(revoke());
  assert.equal(ack.status,204);
  assert.equal(ack.body,null);
  assert.equal(retired,true);
  assert.equal((await second.sessionRequest(view())).status,404);
  assert.equal((await second.snapshotRequest(price(19))).status,404);
  assert.equal((await second.sessionRevokeRequest(revoke())).status,404);
  assert.equal((await first.symbolsRequest(symbols())).status,404);
  assert.equal(await first.retireOwnerSession({trusted:true}),false);
  assert.equal(composeOwnerDataBrowser().callbackRequest,undefined);
  assert.equal(composeOwnerDataBrowser().issueOwnerInvitation,undefined);
  assert.throws(()=>composeOwnerDataBrowser({...opts,browser:{...opts.browser,
    consumeOwnerInvitation:async()=>null}}),/ambiguous_invitation_authority/);
});

test('lost publish receipt rolls back only the exact undelivered owner grant',async()=>{
  const cells=new Map();
  let exchange=0, revocations=0, loseReceipt=true;
  const admission=createDurableOwnerAdmission({
    origin:'https://offline-test.upstash.io',redisToken:'fixture-test-redis-token',
    mobileKey:randomBytes(32),now:()=>100000,
    authorizeCallback:async (_ctx,code)=>({owner:'owner-fixture',account:7,code,scope:'accounts',
      expires:110000,redirectUri:'https://tradelab-ctrader-preview-ro.vercel.app/auth/ctrader/preview34/callback'}),
    market:{async exchangeAdmittedCode(){return {sessionId:String.fromCharCode(65+exchange++).repeat(43),expires:120000};},
      async assertSessionActive(){},async revokeSession(){revocations++;}},
    fetcher:async (_url,req)=>{
      const [op,k,...args]=JSON.parse(req.body);
      let result;
      if(op==='SET'){
        result=cells.has(k)?null:'OK';if(result)cells.set(k,args[0]);
      }else if(op==='GET')result=cells.get(k)??null;
      else if(op==='EVAL'){
        const [n,owner,index,value]=args;assert.equal(n,2);
        if(k.includes('PSETEX')){
          result=cells.has(owner)||cells.has(index)?0:1;
          if(result){
            cells.set(owner,value);cells.set(index,value);
            if(loseReceipt){loseReceipt=false;throw Error('mock response lost after commit');}
          }
        }else{
          result=cells.get(owner)===value?1:0;
          if(result){cells.delete(owner);if(cells.get(index)===value)cells.delete(index);}
        }
      }else assert.fail(op);
      return Response.json({result});
    }
  });
  await assert.rejects(admission.completeOwnerGrant(null,'first-code'));
  assert.equal(revocations,1);
  assert.equal(await admission.findOwnerBinding('owner-fixture',7),null);
  assert.equal([...cells.keys()].some(k=>k.includes(':session:')),false);
  const second=await admission.completeOwnerGrant(null,'second-code');
  assert.equal((await admission.verifyMobileBinding(second.credential,undefined,7)).lease,'B'.repeat(43));
  assert.equal((await admission.findOwnerBinding('owner-fixture',7)).lease,'B'.repeat(43));
  await assert.rejects(admission.completeOwnerGrant(null,'third-code'),/owner_binding_exists/);
  assert.equal((await admission.verifyMobileBinding(second.credential,undefined,7)).lease,'B'.repeat(43));
});

for(const boundary of ['exchange','publish-receipt','replacement'])
test('retired owner cannot retain a synthetic grant after '+boundary,async()=>{
  let active=true,publishes=0,revocations=0,entered,release;
  const cells=new Map(),blocked=new Promise(r=>{release=r;}),started=new Promise(r=>{entered=r;});
  const admission=createDurableOwnerAdmission({
    origin:'https://offline-test.upstash.io',redisToken:'fixture-redis-token',mobileKey:randomBytes(32),
    now:()=>100000,
    authorizeCallback:async()=>({owner:'fixture-owner',account:7,code:'never-provider',
      redirectUri:'https://tradelab-ctrader-preview-ro.vercel.app/auth/ctrader/preview34/callback',
      scope:'accounts',expires:110000}),
    revalidateGrant:async()=>active,
    market:{
      async exchangeAdmittedCode(){
        if(boundary==='exchange'){entered();await blocked;}
        return {sessionId:'L'.repeat(43),expires:120000};
      },
      async assertSessionActive(){},
      async revokeSession(id){assert.equal(id,'L'.repeat(43));revocations++;},
    },
    fetcher:async(_url,req)=>{
      const [op,k,n,a,b,v]=JSON.parse(req.body);
      let result;
      if(op==='SET')result='OK';
      else if(op==='EVAL'&&k.includes('PSETEX')){
        assert.equal(n,2);
        publishes++;
        cells.set(a,v);cells.set(b,v);
        if(boundary!=='exchange'){entered();await blocked;}
        result=1;
      }else if(op==='EVAL'){
        assert.equal(n,2);
        result=0;
        if(cells.get(a)===v){cells.delete(a);if(cells.get(b)===v)cells.delete(b);result=1;}
      }else assert.fail(op);
      return Response.json({result});
    },
  });
  const work=admission.completeOwnerGrant(null,{});
  await Promise.race([started,work.then(()=>assert.fail('gate not reached'))]);
  active=false;
  if(boundary==='replacement'){
    for(const key of cells.keys())cells.set(key,'concurrent replacement bytes');
  }
  release();
  await assert.rejects(work,/owner_callback_retired/);
  assert.equal(publishes,boundary==='exchange'?0:1);
  assert.equal(revocations,1);
  if(boundary==='replacement'){
    assert.deepEqual([...cells.values()],['concurrent replacement bytes','concurrent replacement bytes']);
  }else assert.equal(cells.size,0);
});
