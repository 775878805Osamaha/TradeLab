import test from 'node:test';
import assert from 'node:assert/strict';
import {generateKeyPairSync,createHash,sign,randomBytes} from 'node:crypto';
import {spawn,execFile} from 'node:child_process';
import {promisify} from 'node:util';
import {createServer} from 'node:net';
import {mkdtempSync,rmSync,readFileSync,readdirSync,existsSync,mkdirSync,writeFileSync,appendFileSync} from 'node:fs';
import {Readable} from 'node:stream';
import {EventEmitter} from 'node:events';
import {pathToFileURL,fileURLToPath} from 'node:url';
import {tmpdir} from 'node:os';
import {dirname,join} from 'node:path';
import {setTimeout as sleep} from 'node:timers/promises';
import {createRedisOwnerPasskeyStore} from './owner-passkey-redis.mjs';
import {createOwnerPasskeyProof,ownerPasskeyOrigin,ownerPasskeyRpId} from './owner-passkey-proof.mjs';
import {createOwnerDataCallback} from './owner-data-callback.mjs';
import {createPrivateOwnerConnectFixture} from '../../scripts/owner-connect-fixture.mjs';
import {createOwnerConnectBrowserFixture} from '../../scripts/owner-connect-browser-fixture.mjs';

import {packagePrivateOwnerPasskeyFixture,snapshotPrivatePasskeyAssets,verifyPrivateOwnerPasskeyFixture}
  from '../../scripts/package-private-owner-passkey-fixture.mjs';

const hash=value=>createHash('sha256').update(value).digest();
const appProof='V'.repeat(43);
const id=Buffer.alloc(32,13).toString('base64url');
const userHandle=Buffer.from('owner-fixture-only').toString('base64url');
const pair=generateKeyPairSync('ec',{namedCurve:'prime256v1'});
const jwk=pair.publicKey.export({format:'jwk'});
// COSE_Key kty EC2, alg ES256, P-256 + public X/Y. This test makes real
// signed authenticator assertions; application verification stays in SDK.
const cose=Buffer.concat([Buffer.from('a5010203262001215820','hex'),
 Buffer.from(jwk.x,'base64url'),Buffer.from('225820','hex'),Buffer.from(jwk.y,'base64url')]);
const fixture=()=>({enabled:true,owner:'fixture-owner',account:42,demo:true,permission:'SCOPE_VIEW',
 epoch:'B'.repeat(43),revision:1,credential:{id,userHandle,counter:0,publicKey:cose}});

function signed(challenge,{origin=ownerPasskeyOrigin,rp=ownerPasskeyRpId,flags=5,
 client={},counter=0,key=pair.privateKey,responseId=id,handle=userHandle}={}){
  const bytes=Buffer.from(JSON.stringify({type:'webauthn.get',challenge,origin,crossOrigin:false,...client}));
  const auth=Buffer.alloc(37);
  hash(rp).copy(auth);
  auth[32]=flags;auth.writeUInt32BE(counter,33);
  const signature=sign('SHA256',Buffer.concat([auth,hash(bytes)]),key);
  return {id:responseId,rawId:responseId,type:'public-key',clientExtensionResults:{},
    response:{clientDataJSON:bytes.toString('base64url'),authenticatorData:auth.toString('base64url'),
      signature:signature.toString('base64url'),userHandle:handle}};
}

function harness(){
  const h={record:fixture(),clock:100000,claims:0,commits:0};
  const records=new Map();
  const store={
    async readOwner(){return h.record;},
    async saveChallenge(id,record,ttl){
      assert.match(id,/^[0-9a-f]{64}$/);
      assert.equal(ttl,120000);assert.equal(records.has(id),false);
      records.set(id,structuredClone(record));return true;
    },
    async claim(id){
      h.claims++;
      const record=records.get(id);
      records.delete(id);
      return record;
    },
    async commitVerified(candidate){
      await h.beforeCommit?.();
      const r=h.record;
      if(!r?.enabled||candidate.epoch!==r.epoch||candidate.revision!==r.revision||
        candidate.owner!==r.owner||candidate.account!==r.account||
        candidate.credentialId!==r.credential.id||candidate.counter!==r.credential.counter||
        candidate.expires<=h.clock)return false;
      h.commits++;r.revision++;r.credential.counter=candidate.nextCounter;
      return true;
    },
  };
  return Object.assign(h,{proof:createOwnerPasskeyProof({store,now:()=>h.clock}),records,store});
}

test('verified ES256 passkey binds one immutable trusted DEMO owner and app proof',async()=>{
  const h=harness();
  assert.equal(await h.proof.begin('browser-supplied-owner'),null);
  const begin=await h.proof.begin(appProof);
  assert.equal(begin.options.rpId,ownerPasskeyRpId);
  assert.equal(begin.options.userVerification,'required');
  assert.deepEqual(begin.options.allowCredentials,[]);
  assert.equal([...h.records.keys()].includes(begin.browser),false);
  const response=signed(begin.options.challenge,{counter:3});
  const races=await Promise.all([h.proof.finish(begin.browser,response),h.proof.finish(begin.browser,response)]);
  assert.equal(races.filter(Boolean).length,1);
  assert.deepEqual(races.find(Boolean),{owner:'fixture-owner',account:42,epoch:'B'.repeat(43),
    revision:2,demo:true,permission:'SCOPE_VIEW',appChallenge:appProof,expiresUtcMs:220000});
  assert.equal(h.record.credential.counter,3);
  assert.equal(h.commits,1);
});

test('no signed assertion passes for a wrong RP, origin, challenge, credential, key or UV',async()=>{
  const wrong=generateKeyPairSync('ec',{namedCurve:'prime256v1'}).privateKey;
  for(const variant of [
     {client:{crossOrigin:true}},{client:{topOrigin:ownerPasskeyOrigin}},
     {origin:'https://other.invalid'}, {rp:'other.invalid'}, {flags:1},
     {responseId:'D'.repeat(43)},{key:wrong},{handle:'QA'},
  ]){
    const h=harness(),b=await h.proof.begin(appProof);
    assert.equal(await h.proof.finish(b.browser,signed(b.options.challenge,variant)),null);
    assert.equal(h.commits,0);
    assert.equal(await h.proof.finish(b.browser,signed(b.options.challenge)),null,'challenge was retired');
  }
  const h=harness(),b=await h.proof.begin(appProof);
  assert.equal(await h.proof.finish(b.browser,signed('W'.repeat(43))),null);
});

test('expiry, missing enrollment, and owner revocation during verification fail closed',async()=>{
  const h=harness();
  h.record=null;
  assert.equal(await h.proof.begin(appProof),null);
  h.record=fixture();
  const expired=await h.proof.begin(appProof);
  h.clock+=120000;
  assert.equal(await h.proof.finish(expired.browser,signed(expired.options.challenge)),null);
  const started=await h.proof.begin(appProof);
  h.beforeCommit=async()=>{h.record.enabled=false;};
  assert.equal(await h.proof.finish(started.browser,signed(started.options.challenge)),null);
  assert.equal(h.commits,0);
});

test('zero-counter assertions still have a one-winner enrolled revision fence',async()=>{
  const h=harness();
  const first=await h.proof.begin(appProof),second=await h.proof.begin(appProof);
  const results=await Promise.all([
    h.proof.finish(first.browser,signed(first.options.challenge)),
    h.proof.finish(second.browser,signed(second.options.challenge)),
  ]);
  assert.equal(results.filter(Boolean).length,1);
  assert.equal(h.record.credential.counter,0);
  assert.equal(h.record.revision,2);
});

test('proof-authorized OAuth state is internal, one-use, and rechecks owner revocation',async()=>{
  const h=harness(),c=await h.proof.begin(appProof);
  const proof=await h.proof.finish(c.browser,signed(c.options.challenge));
  const flow=createOwnerDataCallback({clientId:'46509_fixture',key:randomBytes(32),
    now:()=>h.clock,consumeOwnerInvitation:()=>assert.fail('not an operator invite'),
    passkeyAuthority:h.proof});
  assert.equal(await flow.issueFromPasskey({...proof}),null);
  const redirect=await flow.issueFromPasskey(proof);
  assert.equal(await flow.issueFromPasskey(proof),null);
  const u=new URL(redirect.location);
  assert.equal(u.origin,'https://id.ctrader.com');
  assert.equal(u.searchParams.get('scope'),'accounts');
  const capture=ownerPasskeyOrigin+'/auth/ctrader/preview34/callback';
  assert.equal(u.searchParams.get('redirect_uri'),capture);
  const req=new Request(capture+'?'+new URLSearchParams({code:'fixture-callback-code',state:u.searchParams.get('state')}),
    {headers:{cookie:redirect.setCookie.split(';')[0]}});
  const permit=await flow.authorizeCallback(null,req);
  assert.deepEqual(permit,{owner:'fixture-owner',account:42,expires:220000,appChallenge:appProof,
    code:'fixture-callback-code',scope:'accounts',redirectUri:capture});
  assert.equal(await flow.revalidateGrant(permit),true);
  assert.equal(await flow.revalidateGrant({...permit}),false);
  h.record.enabled=false;
  assert.equal(await flow.revalidateGrant(permit),false);
  assert.equal(await flow.authorizeCallback(null,req),null);
});

const redisServer=process.env.TRADELAB_REDIS_FIXTURE_BINARY;
test('two workers verify the same owner enrollment using real isolated Redis CAS and TTL',
 {skip:!redisServer,timeout:15000},async()=>{
  const listener=createServer();
  await new Promise((ok,fail)=>listener.once('error',fail).listen(0,'127.0.0.1',ok));
  const port=String(listener.address().port);
  await new Promise(ok=>listener.close(ok));
  const password=randomBytes(24).toString('base64url');
  const dir=mkdtempSync(join(tmpdir(),'passkey-qa-'));
  const proc=spawn(redisServer,['--port',port,'--bind','127.0.0.1','--protected-mode','yes',
    '--requirepass',password,'--save','','--appendonly','no','--dir',dir],{stdio:'ignore'});
  const exited=new Promise(ok=>{proc.once('close',ok);proc.once('error',ok);});
  const execute=promisify(execFile);
  async function command(...args){
    const {stdout}=await execute(join(dirname(redisServer),'redis-cli'),
      ['-h','127.0.0.1','-p',port,'--json',...args.map(String)],
      {timeout:2000,env:{REDISCLI_AUTH:password}});
    return JSON.parse(stdout);
  }
  try{
    for(let attempt=0;;attempt++){
      try{assert.equal(await command('PING'),'PONG');break;}
      catch(e){if(attempt===20)throw e;await sleep(50);}
    }
    const installation='P'.repeat(43),key='tl-preview:{owner-data-v1}:passkey:'+installation+':enrollment';
    const record=fixture();
    record.credential.publicKey=Buffer.from(record.credential.publicKey).toString('base64url');
    await command('SET',key,JSON.stringify(record),'PX',120000);
    const opts={installation,origin:'https://fixture.upstash.io',token:'fixture-redis-passkey-token',
      fetcher:async (url,{body,headers})=>{
        assert.equal(url,'https://fixture.upstash.io');
        assert.equal(headers.Authorization,'Bearer fixture-redis-passkey-token');
        return Response.json({result:await command(...JSON.parse(body))});
      }};
    const a=createOwnerPasskeyProof({store:createRedisOwnerPasskeyStore(opts)});
    const b=createOwnerPasskeyProof({store:createRedisOwnerPasskeyStore(opts)});
    const fa=await a.begin(appProof),fb=await b.begin(appProof);
    const results=await Promise.all([
      a.finish(fa.browser,signed(fa.options.challenge)),
      b.finish(fb.browser,signed(fb.options.challenge)),
    ]);
    assert.equal(results.filter(Boolean).length,1);
    assert.equal(JSON.parse(await command('GET',key)).revision,2);
    assert.ok((await command('PTTL',key))>0,'compare-and-set must preserve enrollment lifetime');
    assert.deepEqual(await command('KEYS','*'),[key],'both challenges consumed');

    // Use two distinct packaged function/workspace roots, not the source
    // module cache. Only the injected fixture transport can reach local Redis.
    let issues=0,admitOptions=true,withdrawOnSave=false;
    async function packagedWorker(name){
      const fn=packagePrivateOwnerPasskeyFixture(join(dir,name));
      const {handler}=JSON.parse(readFileSync(join(fn,'.vc-config.json')));
      const entry=await import(pathToFileURL(join(fn,handler)));
      const adapter=await import(pathToFileURL(join(fn,
        'preview-ctrader-host/read-data/owner-passkey-redis.mjs')));
      assert.equal((await call(entry.default,'GET','/readiness')).status,404);
      return entry.composeOfflineOwnerPasskeyFunction({
        store:adapter.createRedisOwnerPasskeyStore({...opts,async fetcher(url,args){
          const result=await opts.fetcher(url,args);
          const [op,key]=JSON.parse(args.body);
          if(withdrawOnSave&&name==='a'&&op==='SET'&&key.includes(':challenge:')){
            admitOptions=false;
          }
          return result;
        }}),qualifiedFixture:()=>true,
        authorizeBrowser:()=>admitOptions,
        createOfflineFlow(proof){
          const flow=createOwnerDataCallback({clientId:'46509_fixture',key:randomBytes(32),
            passkeyAuthority:proof,consumeOwnerInvitation:()=>assert.fail('manual fallback')});
          return {issueFromPasskey(...args){issues++;return flow.issueFromPasskey(...args);}};
        },
      });
    }
    const [optionsWorker,verifyWorker]=await Promise.all([packagedWorker('a'),packagedWorker('b')]);
    withdrawOnSave=true;
    const withdrawn=await call(optionsWorker,'POST','/options',{challenge:appChallenge()});
    assert.equal(withdrawn.status,404);
    assert.equal(withdrawn.headers['Set-Cookie'],undefined);
    assert.equal(withdrawn.body,undefined);
    assert.equal(issues,0);
    assert.deepEqual(await command('KEYS','*'),[key]);
    withdrawOnSave=false;
    admitOptions=true;
    const open=async()=>{
      const challenge=appChallenge();
      const begin=await call(optionsWorker,'POST','/options',{challenge});
      assert.equal(begin.status,200);
      return {proof:{challenge,response:signed(begin.body.challenge)},
        cookie:begin.headers['Set-Cookie'][0].split(';')[0]};
    };
    const first=await open(),second=await open();
    const verify=({proof,cookie})=>call(verifyWorker,'POST','/verify',proof,cookie);
    const receipts=await Promise.all([verify(first),verify(second)]);
    assert.deepEqual(receipts.map(r=>r.status).sort(),[200,404]);
    const issued=receipts.find(r=>r.status===200);
    assert.equal(issued.headers['Set-Cookie'].length,2);
    assert.equal(new URL(issued.body.location).searchParams.get('client_id'),'46509_fixture');
    assert.equal(issues,1);
    assert.equal(JSON.parse(await command('GET',key)).revision,3);
    assert.ok((await command('PTTL',key))>0);
    assert.deepEqual(await command('KEYS','*'),[key]);
    const closed=await open();
    await command('DEL',key);
    assert.equal((await verify(closed)).status,404);
    assert.equal(issues,1);
    assert.deepEqual(await command('KEYS','*'),[]);
    await command('SET',key,JSON.stringify(record),'PX',120000);
    const beforeRevocation=await a.begin(appProof);
    await command('DEL',key);
    assert.equal(await b.finish(beforeRevocation.browser,signed(beforeRevocation.options.challenge)),null);
    assert.deepEqual(await command('KEYS','*'),[]);
  }finally{proc.kill();await exited;rmSync(dir,{recursive:true,force:true});}
 });

const connect=ownerPasskeyOrigin+'/auth/ctrader/preview34/owner-connect';
const readiness={enabled:true,protocol:'tradelab.ctrader.owner-connect.v1',scope:'accounts',
  ownerVerification:'passkey_uv_required',demoOnly:true};
const connectHeaders={'Origin':ownerPasskeyOrigin,'Sec-Fetch-Site':'same-origin','Content-Type':'application/json'};
const appChallenge=()=>randomBytes(32).toString('base64url');
function post(endpoint,json,headers={}){
  return new Request(connect+endpoint,{method:'POST',headers:{...connectHeaders,...headers},body:JSON.stringify(json)});
}
function fixtureController({clientId='46509_fixture',browserPolicy=()=>true}={}){
  const h=harness(),gate={admitted:true,qualified:true,attempts:0,redirects:0,options:0};
  const flow=createOwnerDataCallback({clientId,key:randomBytes(32),now:()=>h.clock,
    consumeOwnerInvitation:()=>assert.fail('manual invite never allowed'),passkeyAuthority:h.proof});
  let pastFinish=null,pastIssue=null;
  const handler=createPrivateOwnerConnectFixture({
    proof:{
      discardUnpublishedChallenge:(...args)=>h.proof.discardUnpublishedChallenge(...args),
      ownerAvailable:signal=>h.proof.ownerAvailable(signal),
      begin:(...args)=>{gate.options++;return h.proof.begin(...args);},
      async finish(...args){
        const checked=await h.proof.finish(...args);
        await pastFinish?.();
        return checked;
      },
    },
    flow:{async issueFromPasskey(...args){
      gate.redirects++;
      const issued=await flow.issueFromPasskey(...args);
      await pastIssue?.();
      return issued;
    }},
    qualifiedFixture:async()=>gate.qualified,
    authorizeBrowser:async(req,pins)=>{gate.attempts++;return gate.admitted&&await browserPolicy(req,pins)===true;},
  });
  return {h,handler,flow,gate,onFinish:callback=>{pastFinish=callback;},
    onIssue:callback=>{pastIssue=callback;}};
}
async function start({handler},challenge){
  const result=await handler(post('/options',{challenge}));
  assert.equal(result.status,200);
  assert.equal(result.headers.get('location'),null,'challenge alone never starts OAuth');
  assert.equal(result.headers.get('cache-control'),'no-store');
  const all=result.headers.getSetCookie();
  assert.equal(all.length,1);
  assert.match(all[0],/^__Host-tl-ct-owner-passkey=[A-Za-z0-9_-]{43}; Max-Age=120; Path=\/; Secure; HttpOnly; SameSite=Strict$/);
  return {options:await result.json(),cookie:all[0].split(';')[0]};
}

test('unmounted owner-connect fixture advertises enrolled readiness without issuing proof and rejects unapproved browsers',
  async()=>{
  const f=fixtureController(),challenge=appChallenge();
  const ready=await f.handler(new Request(connect+'/readiness'));
  assert.deepEqual(await ready.json(),readiness);
  assert.match(ready.headers.get('Content-Security-Policy'),/frame-ancestors 'none'/);
  assert.equal(ready.headers.getSetCookie().length,0);
  const wrong=[
    new Request(connect+'#challenge='+challenge),
    new Request(connect+'/readiness?x=1'),
    new Request(connect+'/readiness',{headers:{Authorization:'Bearer not-for-fixture'}}),
    post('/options',{challenge},{Origin:'https://wrong.invalid'}),
    post('/options',{challenge},{'Sec-Fetch-Site':'cross-site'}),
    post('/options',{challenge},{Authorization:'Bearer not-for-fixture'}),
    post('/options',{challenge},{'Content-Length':'300'}),
    post('/options',{challenge,extra:'x'.repeat(260)}),
    post('/verify',{challenge,response:{}}),
    post('/verify',{challenge,response:{}},{Cookie:
      '__Host-tl-ct-owner-passkey='+challenge+'; __Host-tl-ct-owner-passkey='+challenge}),
  ];
  for(const req of wrong)assert.equal((await f.handler(req)).status,404);
  f.gate.qualified={not:'a Boolean'};
  assert.equal((await f.handler(post('/options',{challenge}))).status,404);
  assert.equal(f.gate.attempts,0);
  f.gate.qualified=true;f.gate.admitted=false;
  assert.equal((await f.handler(post('/options',{challenge}))).status,404);
  assert.equal(f.gate.options,0);assert.equal(f.h.claims,0);assert.equal(f.gate.redirects,0);
});

test('unmounted owner-connect fixture requires one genuine signed assertion for a read-only callback binding',
  async()=>{
  const f=fixtureController(),challenge=appChallenge(),{options,cookie}=await start(f,challenge);
  const submit=()=>f.handler(post('/verify',{challenge,response:signed(options.challenge,{counter:3})},{Cookie:cookie}));
  const responses=await Promise.all([submit(),submit()]);
  assert.deepEqual(responses.map(x=>x.status).sort(),[200,404]);
  assert.equal(f.h.commits,1);assert.equal(f.gate.redirects,1);
  const worked=responses.find(x=>x.ok),cookies=worked.headers.getSetCookie();
  assert.match(cookies[0],/Max-Age=0; Path=\/; Secure; HttpOnly; SameSite=Strict$/);
  const url=new URL((await worked.json()).location);
  assert.equal(url.origin,'https://id.ctrader.com');
  assert.equal(url.searchParams.get('scope'),'accounts');
  assert.equal(url.searchParams.get('client_id'),'46509_fixture');
  const redirect=url.searchParams.get('redirect_uri');
  const exchange=new Request(redirect+'?'+new URLSearchParams({
    state:url.searchParams.get('state'),code:'fixture-broker-code-never-exchanged'}),
  {headers:{Cookie:cookies[1].split(';')[0]}});
  const bound=await f.flow.authorizeCallback(null,exchange);
  assert.equal(bound.appChallenge,challenge);
  assert.equal(bound.account,42);
  assert.equal(bound.scope,'accounts');
});

test('unmounted owner-connect fixture fences app mismatch, revoked authorization and nonfixture client IDs',
  async()=>{
  for(const effect of ['different-intent','admission-revoked','qualification-revoked','nonfixture-client']){
    const f=fixtureController({clientId:effect==='nonfixture-client'?'46509_demo_only_test_never_used':'46509_fixture'});
    const challenge=appChallenge(),{options,cookie}=await start(f,challenge);
    if(effect==='admission-revoked')f.onFinish(()=>{f.gate.admitted=false;});
    if(effect==='qualification-revoked')f.onFinish(()=>{f.gate.qualified=false;});
    const response=await f.handler(post('/verify',{
      challenge:effect==='different-intent'?appChallenge():challenge,
      response:signed(options.challenge,{counter:3}),
    },{Cookie:cookie}));
    assert.equal(response.status,404);
    assert.equal(response.headers.getSetCookie().length,0);
    assert.equal(f.gate.redirects,effect==='nonfixture-client'?1:0);
  }
});

test('offline owner session does not deliver the issued response after late admission withdrawal',async()=>{
  for(const revoke of ['admitted','qualified']){
    const f=fixtureController(),challenge=appChallenge(),{options,cookie}=await start(f,challenge);
    f.onIssue(()=>{f.gate[revoke]=false;});
    const response=await f.handler(post('/verify',{
      challenge,response:signed(options.challenge,{counter:3}),
    },{Cookie:cookie}));
    assert.equal(f.gate.redirects,1);
    assert.equal(f.h.commits,1);
    assert.equal(response.status,404);
    assert.equal(response.headers.getSetCookie().length,0);
    assert.equal(response.headers.get('location'),null);
    assert.equal(await response.text(),'');
  }
});

function connectedBrowserFixture(f,challenge,boundRequests,{trusted=true}={}){
  const calls=[],location={href:connect+'#challenge='+challenge};
  let passkeyCookie='',providerCookie='';
  const browser=createOwnerConnectBrowserFixture({
    location,history:{replaceState(_state,_title,path){
      calls.push('strip');location.href=new URL(path,location.href).href;
    }},
    PublicKeyCredential:{parseRequestOptionsFromJSON(options){
      calls.push('parse');assert.equal(options.userVerification,'required');return options;
    }},
    navigator:{credentials:{async get({publicKey,signal}){
      calls.push('get');signal.throwIfAborted();
      const response=signed(publicKey.challenge,{counter:3});
      return {toJSON(){calls.push('encode');return response;}};
    }}},
    allowed:async()=>true,
    async fetcher(relative,init){
      assert.equal(location.href,connect,'no requests before fragment removal');
      assert.equal(init.credentials,'same-origin');assert.equal(init.redirect,'error');
      const requestUrl=new URL(relative,ownerPasskeyOrigin);
      assert.equal(requestUrl.origin,ownerPasskeyOrigin);
      calls.push(requestUrl.pathname.split('/').at(-1));
      const req=new Request(requestUrl,{...init,headers:{...init.headers,
        Origin:ownerPasskeyOrigin,'Sec-Fetch-Site':'same-origin',
        ...(passkeyCookie?{Cookie:passkeyCookie}:{})}});
      if(trusted)boundRequests.add(req);
      const res=await f.handler(req);
      for(const cookie of res.headers.getSetCookie()){
        if(cookie.startsWith('__Host-tl-ct-owner-passkey=')){
          assert.match(cookie,/Secure; HttpOnly; SameSite=Strict$/);
          passkeyCookie=/Max-Age=0;/.test(cookie)?'':cookie.split(';',1)[0];
        }else if(cookie.startsWith('__Host-tl-ct-owner-data=')){
          assert.match(cookie,/Secure; HttpOnly; SameSite=Lax$/);
          providerCookie=cookie.split(';',1)[0];
        }else assert.fail('unrecognized fixture cookie');
      }
      return res;
    },
  });
  return {browser,calls,location,get passkeyCookie(){return passkeyCookie;},
    get providerCookie(){return providerCookie;}};
}

test('offline browser fixture binds app intent into a verified read-only callback',async()=>{
  const challenge=appChallenge(),boundRequests=new WeakSet();
  const f=fixtureController({browserPolicy:(r,p)=>boundRequests.has(r)&&
    p.appChallenge===challenge&&r.headers.get('origin')===ownerPasskeyOrigin});
  const b=connectedBrowserFixture(f,challenge,boundRequests);
  assert.deepEqual(b.calls,['strip']);
  const done=await b.browser.run();
  assert.equal(done.status,'verified_fixture');
  assert.deepEqual(b.calls,['strip','options','parse','get','encode','verify']);
  assert.equal(b.location.href,connect);
  assert.equal(b.passkeyCookie,'');assert.ok(b.providerCookie);
  assert.equal(f.h.commits,1);assert.equal(f.gate.redirects,1);
  const url=new URL(done.location);
  assert.equal(url.searchParams.get('client_id'),'46509_fixture');
  const callback=new Request(url.searchParams.get('redirect_uri')+'?'+new URLSearchParams({
    state:url.searchParams.get('state'),code:'synthetic-never-exchanged'}),
    {headers:{Cookie:b.providerCookie}});
  const grant=await f.flow.authorizeCallback(null,callback);
  assert.equal(grant.appChallenge,challenge);assert.equal(grant.account,42);assert.equal(grant.scope,'accounts');
  assert.deepEqual(await b.browser.run(),{status:'unavailable'});
});

test('offline browser composition requires trusted admission and exact app intent',async()=>{
  for(const kind of ['not-admitted','mismatched-app-intent']){
    const challenge=appChallenge(),boundRequests=new WeakSet();
    const f=fixtureController({browserPolicy:(r,p)=>boundRequests.has(r)&&
      p.appChallenge===challenge&&r.headers.get('origin')===ownerPasskeyOrigin});
    const b=connectedBrowserFixture(f,kind==='mismatched-app-intent'?appChallenge():challenge,
      boundRequests,{trusted:kind!=='not-admitted'});
    assert.deepEqual(await b.browser.run(),{status:'unavailable'});
    assert.equal(f.gate.options,0);assert.equal(f.h.commits,0);assert.equal(f.gate.redirects,0);
    assert.equal(b.providerCookie,'');assert.equal(b.location.href,connect);
  }
});

async function call(handle,verb,suffix,body,cookie){
  const req=Object.assign(Readable.from(body?[Buffer.from(JSON.stringify(body))]:[]),{
    url:new URL(connect).pathname+suffix,method:verb,headers:{
      host:ownerPasskeyRpId,origin:ownerPasskeyOrigin,'sec-fetch-site':'same-origin',
      'content-type':'application/json',...(cookie?{cookie}:{}),
    },
  });
  const result={};
  const res=Object.assign(new EventEmitter(),{
    writeHead(status,headers){Object.assign(result,{status,headers});},
    end(bytes){if(bytes?.length)result.body=JSON.parse(bytes.toString());},
  });
  await handle(req,res);
  return result;
}

test('isolated .func imports its sealed SDK and real synthetic signature with no deployment output',async t=>{
  const root=mkdtempSync(join(tmpdir(),'tl-owner-func-'));
  t.after(()=>rmSync(root,{recursive:true,force:true}));
  const out=join(root,'offline'),fn=packagePrivateOwnerPasskeyFixture(out);
  assert.deepEqual(readdirSync(out),['offline-owner-passkey.func']);
  assert.equal(existsSync(join(fn,'node_modules/ws')),false);
  assert.deepEqual(readdirSync(join(fn,'scripts')),['owner-connect-fixture.mjs']);
  assert.deepEqual(readdirSync(join(fn,'preview-ctrader-host/read-data')).sort(),
    ['owner-connect-transport.mjs','owner-passkey-proof.mjs','owner-passkey-redis.mjs']);
  assert.throws(()=>packagePrivateOwnerPasskeyFixture(out),{code:'EEXIST'});
  const {handler,runtime}=JSON.parse(readFileSync(join(fn,'.vc-config.json')));
  assert.equal(runtime,'nodejs22.x');
  const entry=await import(pathToFileURL(join(fn,handler)));
  const h=harness();
  let admitted=false,issues=0;
  const app=entry.composeOfflineOwnerPasskeyFunction({store:h.store,now:()=>h.clock,
    qualifiedFixture:()=>true,authorizeBrowser:()=>admitted,
    createOfflineFlow(proof){
      const flow=createOwnerDataCallback({clientId:'46509_fixture',key:randomBytes(32),
        now:()=>h.clock,passkeyAuthority:proof,consumeOwnerInvitation:()=>assert.fail('manual fallback')});
      return {issueFromPasskey(...args){issues++;return flow.issueFromPasskey(...args);}};
    },
  });
  assert.equal((await call(entry.default,'GET','/readiness')).status,404);
  assert.deepEqual((await call(app,'GET','/readiness')).body,readiness);
  const enrollment=h.record;
  for(const nonready of [null,{...enrollment,enabled:false},{...enrollment,demo:false}]){
    h.record=nonready;
    const response=await call(app,'GET','/readiness');
    assert.equal(response.status,404);
    assert.equal(response.body,undefined);
    assert.equal(response.headers['Set-Cookie'],undefined);
  }
  h.record=enrollment;
  assert.equal(h.records.size,0);
  assert.equal(issues,0);
  const challenge=appChallenge();
  assert.equal((await call(app,'POST','/options',{challenge})).status,404);
  assert.equal(h.records.size,0);
  admitted=true;
  const begin=await call(app,'POST','/options',{challenge});
  assert.equal(begin.status,200);
  assert.equal(begin.headers['Set-Cookie'].length,1);
  assert.equal(begin.headers.location,undefined);
  assert.equal(issues,0);
  const cookie=begin.headers['Set-Cookie'][0].split(';')[0];
  const proof={challenge,response:signed(begin.body.challenge)};
  const checked=await call(app,'POST','/verify',proof,cookie);
  assert.equal(checked.status,200);
  assert.equal(new URL(checked.body.location).searchParams.get('client_id'),'46509_fixture');
  assert.equal(new URL(checked.body.location).searchParams.get('scope'),'accounts');
  assert.equal(checked.headers.location,undefined);
  assert.equal(checked.headers['Set-Cookie'].length,2,'no joined cookie headers');
  assert.equal((await call(app,'POST','/verify',proof,cookie)).status,404);
  assert.equal(issues,1);
});

test('retained offline package matches the audited output closure and launcher',t=>{
  const root=mkdtempSync(join(tmpdir(),'tl-retained-owner-func-'));
  t.after(()=>rmSync(root,{recursive:true,force:true}));
  const parent=join(root,'candidate'),fn=packagePrivateOwnerPasskeyFixture(parent);
  verifyPrivateOwnerPasskeyFixture(parent);
  const unexpected=join(parent,'config.json');
  writeFileSync(unexpected,'{}');
  assert.throws(()=>verifyPrivateOwnerPasskeyFixture(parent),/private_passkey_output_mismatch/);
  rmSync(unexpected);
  const manifest=join(fn,'.vc-config.json'),before=readFileSync(manifest);
  appendFileSync(manifest,' ');
  assert.throws(()=>verifyPrivateOwnerPasskeyFixture(parent),/private_passkey_output_mismatch/);
  writeFileSync(manifest,before);
  rmSync(join(fn,'scripts','owner-connect-fixture.mjs'));
  assert.throws(()=>verifyPrivateOwnerPasskeyFixture(parent),/private_passkey_output_mismatch/);
});

test('offline SDK asset seal refuses an altered runtime file',t=>{
  const target=mkdtempSync(join(tmpdir(),'tl-owner-assets-'));
  t.after(()=>rmSync(target,{recursive:true,force:true}));
  const gateway=fileURLToPath(new URL('../../',import.meta.url));
  writeFileSync(join(target,'package-lock.json'),readFileSync(join(gateway,'package-lock.json')),{flag:'wx'});
  for(const [path,bytes] of snapshotPrivatePasskeyAssets(gateway)){
    const destination=join(target,path);
    mkdirSync(dirname(destination),{recursive:true});
    writeFileSync(destination,bytes,{flag:'wx'});
  }
  assert.equal(snapshotPrivatePasskeyAssets(target).length,742);
  appendFileSync(join(target,'node_modules/@simplewebauthn/server/esm/index.js'),'\n// altered fixture\n');
  assert.throws(()=>snapshotPrivatePasskeyAssets(target),/private_passkey_asset_mismatch/);
});

test('a counter commit acknowledged after expiry cannot issue a proof',async()=>{
  const h=harness(),b=await h.proof.begin(appProof);
  const commit=h.store.commitVerified;
  h.store.commitVerified=async value=>{
    const result=await commit(value);
    h.clock=value.expires;
    return result;
  };
  assert.equal(await h.proof.finish(b.browser,signed(b.options.challenge)),null);
  assert.equal(h.commits,1);
  assert.equal(await h.proof.finish(b.browser,signed(b.options.challenge)),null);
});

// End-to-end offline recovery. Fixture owner authority, provider and Redis
// are local. Passkey signatures, mobile MAC, lease and handoff use real code.
import {trustedAdmission} from '../vercel/trusted-admission.mjs';
import {createProtectedResume,createOwnerSelfServiceCandidate} from '../vercel/owner-self-service-candidate.mjs';
import {createOwnerConnectBrowser} from './owner-connect-browser.mjs';
import {createReadLeaseVault} from './read-lease.mjs';
import {createDurableOwnerAdmission} from './durable-owner-admission.mjs';
import {createOwnerHandoff,createDurableOwnerDelivery} from './owner-data-handoff.mjs';
import {createOwnerDataRedeem} from './owner-data-http.mjs';

const randomId=()=>randomBytes(32).toString('base64url');
const b64hash=text=>hash(text).toString('base64url');
const client='46509_local';
async function recoveryScenario(){
  const h=harness(),now=()=>h.clock,epoch=randomId();
  h.record.epoch=epoch;
  const app=randomId(),cookie=randomId(),installation=randomId(),owner=h.record.owner,account=h.record.account;
  const existing=new Map(),indices=new Map(),transfers=new Map();
  let exchanges=0,revokes=0,refreshes=0,binds=0;
  const vault=createReadLeaseVault({key:randomBytes(32),now,lifeMs:100000,
    store:{read:async k=>existing.get(k)??null,compareAndSet:async(k,old,next)=>{
      if((existing.get(k)??null)!==old)return false;existing.set(k,next);return true;
    }},attest:async()=>({permissionScope:h.scope??'SCOPE_VIEW',
      accounts:[{accountId:String(account),isLive:h.live??false}]}),
    refresh:()=>{refreshes++;throw Error('no_refresh');}});
  const market={
    verifiedAccessUntil:vault.verifiedAccessUntil,assertSessionActive:vault.active,
    revokeSession:()=>{revokes++;throw Error('no_revocation');},
    exchangeAdmittedCode:async()=>{
      if(++exchanges!==1)throw Error('no_second_exchange');
      return vault.admit({accountId:String(account),grant:{access:randomId(),refresh:randomId(),until:180000}});
    },
  };
  const admission=createDurableOwnerAdmission({origin:'https://offline.upstash.io',redisToken:'offline-test-token',
    mobileKey:randomBytes(32),market,now,
    authorizeCallback:async()=>({owner,account,code:'offline',scope:'accounts',expires:120000,
      redirectUri:ownerPasskeyOrigin+'/auth/ctrader/preview34/callback'}),
    fetcher:async (_,{body})=>{
      const [op,k,a,b,c,v]=JSON.parse(body);
      if(op==='GET')return Response.json({result:indices.get(k)??null});
      if(op==='SET'&&!indices.has(k)){indices.set(k,a);return Response.json({result:'OK'});}
      if(op==='EVAL'&&k.includes('PSETEX')&&a===2&&!indices.has(b)&&!indices.has(c)){
        indices.set(b,v);indices.set(c,v);return Response.json({result:1});
      }
      throw Error('unexpected_write');
    }});
  // Seed the preexisting synthetic lease once, before the recovery operation.
  const prior=await admission.completeOwnerGrant({},{}),original=[...indices];
  const encrypted=[...existing];
  const delivery=createDurableOwnerDelivery({admission,handoff:createOwnerHandoff({
    encryptionKey:randomBytes(32),now,store:{async putOnce(k,v,ttl){
      if(transfers.has(k))return false;
      transfers.set(k,v);h.ttl=ttl;
      if(h.drop)throw Error('lost_ack');
      return true;
    },read:async k=>transfers.get(k),consume:async(k,v)=>transfers.get(k)===v&&transfers.delete(k)}})});
  const base={installation,owner,account,epoch,origin:ownerPasskeyOrigin,scope:'accounts',demo:true,
    ownerVerified:true,installationVerified:true,accountVerified:true,passkeyUV:true,runtimeQualified:true,
    inventory:'existing_attested',authorization:'approved_resume_once',credentialDigest:b64hash(prior.credential),
    browserDigest:b64hash(cookie),appChallenge:null,approvalId:randomId(),issued:now(),expires:now()+30000};
  let raw=JSON.stringify(base);
  const authority={read:async()=>raw,loadExistingCredential:async()=>h.missing?null:prior.credential,
    async verifyConnectionBinding(pins){
      binds++;
      return h.denied||h.withdraw&&binds>1?null:{...pins,expires:now()+19000,...h.receipt};
    },
    async compareAndSet(_id,before,after){
      if(raw!==before)return false;
      raw=after;
      if(h.ambiguous&&JSON.parse(after).authorization==='resume_pending')throw Error('ack_lost');
      return true;
    }};
  const guard=trustedAdmission({mode:'resume',installation,authority,now});
  const {handle}=createProtectedResume({...guard,clientId:client,now,proof:h.proof,
    recovery:{inspect:async(...args)=>!!await admission.existingMobileAccess(...args),resume:delivery.resumeExisting}});
  const request=async(suffix,body,extra='')=>handle(new Request(connect+suffix,body?{method:'POST',
    headers:{cookie:'__Host-tl-owner='+cookie+extra,origin:ownerPasskeyOrigin,'sec-fetch-site':'same-origin',
      'content-type':'application/json'},body:JSON.stringify(body)}:{}));
  function browser(){
    const location={href:connect+'#challenge='+b64hash(app)};
    let passkey='';
    return createOwnerConnectBrowser({location,clientId:client,resumeOnly:true,allowed:()=>true,
      history:{replaceState:(_a,_b,path)=>{location.href=ownerPasskeyOrigin+path;}},
      PublicKeyCredential:{parseRequestOptionsFromJSON:x=>x},
      navigator:{credentials:{get:async({publicKey})=>({toJSON:()=>signed(publicKey.challenge)})}},
      fetcher:async(path,init)=>{
        const res=await request(path.slice(new URL(connect).pathname.length),JSON.parse(init.body),passkey);
        const session=res.headers.get('set-cookie');
        if(session)passkey='; '+session.split(';')[0];
        if(h.redirect&&path.endsWith('/verify')&&res.status===200)
          return Response.json({location:h.redirect},{headers:res.headers});
        return res;
      }});
  }
  const redeem=createOwnerDataRedeem({enabled:true,delivery,authorizeSession:admission.activeMobileSession,now});
  return Object.assign(h,{app,request,guard,prior,browser,read:()=>JSON.parse(raw),
    replace:changes=>{raw=JSON.stringify({...base,...changes});},count:()=>binds,
    verifyUnchanged(){
      assert.deepEqual([...indices],original);assert.deepEqual([...existing],encrypted);
      assert.deepEqual([exchanges,revokes,refreshes],[1,0,0]);
    },
    redeem:(ticket,verifier)=>redeem(new Request(ownerPasskeyOrigin+'/auth/ctrader/preview34/data-redeem',
      {method:'POST',headers:{'content-type':'application/json'},body:JSON.stringify({ticket,verifier})})),
  });
}
test('EP39 recovery uses an exact five-field discovery before PKCE, signed UV and an existing session only',async()=>{
  const h=await recoveryScenario();
  assert.deepEqual(await (await h.request('/readiness')).json(),{enabled:true,
    protocol:'tradelab.ctrader.owner-connect.v1',scope:'accounts',ownerVerification:'passkey_uv_required',demoOnly:true});
  assert.equal(h.read().appChallenge,null);
  assert.equal(h.guard.reserveNewAuthorization,undefined);
  const result=await h.browser().run();
  assert.equal(result.status,'verified');
  const target=new URL(result.location);
  assert.equal(target.origin+target.pathname,ownerPasskeyOrigin+'/tradelab-preview34/ctrader-return');
  assert.equal(target.search,'');
  const ticket=new URLSearchParams(target.hash.slice(1)).get('data_ticket');
  assert.equal(h.ttl,19000);assert.equal(h.count(),2);
  assert.equal((await h.redeem(ticket,randomId())).status,404);
  const receipt=await (await h.redeem(ticket,h.app)).json();
  assert.deepEqual(Object.keys(receipt).sort(),['accountId','expiresUtcMs','permission','sessionToken']);
  assert.equal(receipt.permission,'read_only');assert.equal(receipt.accountId,'42');
  assert.ok(receipt.sessionToken===h.prior.credential);
  assert.equal((await h.redeem(ticket,h.app)).status,404);
  assert.equal((await h.request('/readiness')).status,404);
  assert.equal(h.read().authorization,'resume_pending');
  h.verifyUnchanged();
});
test('a missing session, stale inventory, modified proof, Live or Trade never starts recovery or OAuth',async()=>{
  const h=await recoveryScenario();
  for(const changes of [{inventory:'unknown'},{authorization:'approved_new_once'},
    {expires:h.clock},{passkeyUV:false},{credentialDigest:randomId()},{installationVerified:false}]){
    h.replace(changes);
    assert.equal((await h.request('/readiness')).status,404);
  }
  h.replace({});
  for(const [key,value] of [['scope','SCOPE_TRADE'],['live',true],['missing',true]]){
    h[key]=value;assert.equal((await h.request('/readiness')).status,404);delete h[key];
  }
  for(const receipt of [{installation:randomId()},{approvalId:randomId()},{expires:h.clock},
    {appChallenge:randomId()},{browserDigest:randomId()}]){
    h.receipt=receipt;
    assert.equal((await h.request('/options',{challenge:b64hash(h.app)})).status,404);
    assert.equal(h.read().appChallenge,null);
  }
  h.verifyUnchanged();
});
test('independent device binding serializes competing challenges without a first-browser shortcut',async()=>{
  const h=await recoveryScenario(),a=b64hash(h.app),b=randomId();
  const options=challenge=>h.request('/options',{challenge});
  h.denied=true;assert.equal((await options(a)).status,404);
  h.denied=false;
  const jobs=await Promise.all([options(a),options(b)]);
  assert.deepEqual(jobs.map(r=>r.status).sort(),[200,404]);
  const lost=h.read().appChallenge===a?b:a;
  assert.equal((await options(lost)).status,404);
  h.verifyUnchanged();
});
test('lost CAS or handoff replies cannot revoke the incumbent, retry or fall back to OAuth',async()=>{
  for(const key of ['drop','ambiguous']){
    const h=await recoveryScenario();h[key]=true;
    assert.equal((await h.browser().run()).status,'unavailable');
    assert.equal((await h.browser().run()).status,'unavailable');
    assert.equal(h.read().authorization,'resume_pending');h.verifyUnchanged();
  }
});
test('resume-only candidate refuses provider callback and data-start before loading a runtime',async()=>{
  const h=await recoveryScenario(),serve=createOwnerSelfServiceCandidate({...h.guard,env:{}});
  for(const suffix of ['callback?code=offline','data-start']){
    let status;
    await serve({url:'/auth/ctrader/preview34/'+suffix},{writeHead:x=>status=x,end(){}});
    assert.equal(status,404);
  }
  assert.throws(()=>createOwnerSelfServiceCandidate({...h.guard,reserveNewAuthorization:()=>{}}));
});

test('recovery fails closed if independent binding is withdrawn or a pre-bound row lacks a receipt',async()=>{
  for(const cold of [true,false]){
    const h=await recoveryScenario();
    if(cold){h.replace({appChallenge:b64hash(h.app)});h.denied=true;}
    else h.withdraw=true;
    assert.equal((await h.browser().run()).status,'unavailable');
    assert.equal(h.read().authorization,'approved_resume_once');h.verifyUnchanged();
  }
});
test('recovery browser rejects OAuth, foreign and contaminated return links after UV',async()=>{
  const target='/tradelab-preview34/ctrader-return#data_ticket='+randomId();
  const q=new URLSearchParams({client_id:client,product:'web',scope:'accounts',state:randomId(),
    redirect_uri:ownerPasskeyOrigin+'/auth/ctrader/preview34/callback'});
  for(const redirect of ['https://id.ctrader.com/my/settings/openapi/grantingaccess/?'+q,
      'https://example.org'+target,ownerPasskeyOrigin+target+'&state=unsafe']){
    const h=await recoveryScenario();h.redirect=redirect;
    assert.equal((await h.browser().run()).status,'unavailable');
    assert.equal(h.read().authorization,'resume_pending');h.verifyUnchanged();
  }
});
