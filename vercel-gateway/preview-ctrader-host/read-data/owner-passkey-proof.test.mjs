import test from 'node:test';
import assert from 'node:assert/strict';
import {generateKeyPairSync,createHash,sign,randomBytes} from 'node:crypto';
import {spawn,execFile} from 'node:child_process';
import {promisify} from 'node:util';
import {createServer} from 'node:net';
import {mkdtempSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {dirname,join} from 'node:path';
import {setTimeout as sleep} from 'node:timers/promises';
import {createRedisOwnerPasskeyStore} from './owner-passkey-redis.mjs';
import {createOwnerPasskeyProof,ownerPasskeyOrigin,ownerPasskeyRpId} from './owner-passkey-proof.mjs';
import {createOwnerDataCallback} from './owner-data-callback.mjs';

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
 counter=0,key=pair.privateKey,responseId=id,handle=userHandle}={}){
  const bytes=Buffer.from(JSON.stringify({type:'webauthn.get',challenge,origin,crossOrigin:false}));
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
  return Object.assign(h,{proof:createOwnerPasskeyProof({store,now:()=>h.clock}),records});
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
  h.record.enabled=false;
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
    const beforeRevocation=await a.begin(appProof);
    await command('DEL',key);
    assert.equal(await b.finish(beforeRevocation.browser,signed(beforeRevocation.options.challenge)),null);
    assert.deepEqual(await command('KEYS','*'),[]);
  }finally{proc.kill();await exited;rmSync(dir,{recursive:true,force:true});}
 });
