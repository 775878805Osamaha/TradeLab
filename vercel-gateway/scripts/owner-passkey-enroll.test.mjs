import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash,generateKeyPairSync,randomBytes,sign} from 'node:crypto';
import {createServer} from 'node:net';
import {execFile,spawn} from 'node:child_process';
import {mkdtempSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {dirname,join} from 'node:path';
import {setTimeout as sleep} from 'node:timers/promises';
import {promisify} from 'node:util';
import {createPrivatePasskeyRegistrar,privatePasskeyAuthority} from './owner-passkey-enroll.mjs';
import {createPrivatePasskeyEnrollmentStore} from './owner-passkey-enroll-store.mjs';
import {createRedisOwnerPasskeyStore} from '../preview-ctrader-host/read-data/owner-passkey-redis.mjs';
const origin='https://tradelab-ctrader-preview-ro.vercel.app',rpID=new URL(origin).hostname;
const nonce=()=>randomBytes(32).toString('base64url');
const sha=value=>createHash('sha256').update(value).digest();
const key=generateKeyPairSync('ec',{namedCurve:'prime256v1'});
const jwk=key.publicKey.export({format:'jwk'});
const rawId=Buffer.alloc(32,9),id=rawId.toString('base64url');
const cose=Buffer.concat([Buffer.from('a5010203262001215820','hex'),Buffer.from(jwk.x,'base64url'),
  Buffer.from('225820','hex'),Buffer.from(jwk.y,'base64url')]);
function clientData(type,challenge,origin, crossOrigin){
  return Buffer.from(JSON.stringify({type,challenge,origin,crossOrigin}));
}
function authenticator(flags,count){
  const bytes=Buffer.alloc(37);sha(rpID).copy(bytes);bytes[32]=flags;bytes.writeUInt32BE(count,33);return bytes;
}
function registration(options,{site=origin,flags=0x45}={}){
  const ad=Buffer.concat([authenticator(flags,0),Buffer.alloc(16),Buffer.from([0,rawId.length]),rawId,cose]);
  const att=Buffer.concat([Buffer.from('a363666d74646e6f6e656761747453746d74a068617574684461746158','hex'),
    Buffer.from([ad.length]),ad]);
  return {type:'public-key',id,rawId:id,clientExtensionResults:{},
    response:{clientDataJSON:clientData('webauthn.create',options.challenge,site,false).toString('base64url'),
      attestationObject:att.toString('base64url')}};
}
function assertion(options,userHandle,{flags=5,count=3,site=origin,crossOrigin=false,privateKey=key.privateKey}={}){
  const client=clientData('webauthn.get',options.challenge,site,crossOrigin),auth=authenticator(flags,count);
  return {type:'public-key',id,rawId:id,clientExtensionResults:{},
    response:{clientDataJSON:client.toString('base64url'),authenticatorData:auth.toString('base64url'),
      signature:sign('sha256',Buffer.concat([auth,sha(client)]),privateKey).toString('base64url'),userHandle}};
}
const fixturePins=()=>({owner:'fixture-owner',account:42,demo:true,permission:'SCOPE_VIEW',
  installation:nonce(),authorizationEpoch:nonce(),release:'a'.repeat(40)});
function harness(){
  const h={now:10000,active:true,record:null,writes:0,attempts:0};
  const op={},pins=fixturePins(),stages=new Map();
  const store={async save(i,id,value,max){
    assert.equal(i,pins.installation);assert.match(id,/^[a-f0-9]{64}$/);assert.equal(max,120000);
    if(stages.has(i+id))return false;stages.set(i+id,structuredClone(value));return true;
  },async take(i,id){const row=stages.get(i+id);stages.delete(i+id);return row;},
  async installInitial({authority,record,expires}){
    h.attempts++;await h.beforeInstall?.();
    if(!h.active||JSON.stringify(authority)!==JSON.stringify(privatePasskeyAuthority(pins))||
       expires<=h.now||h.record)return false;
    h.record=structuredClone(record);h.writes++;return true;
  }};
  const f=createPrivatePasskeyRegistrar({store,authorizeOperator:async x=>x===op&&h.active?{...pins}:null,now:()=>h.now});
  return Object.assign(h,{f,op,pins});
}
async function pending({f,op}){
  const a=await f.begin(op);assert(a);
  const b=await f.register(op,{handle:a.handle,response:registration(a.options)});assert(b);
  return {a,b};
}
test('registration plus a separately signed UV assertion installs only once',async()=>{
  const h=harness();assert.equal(await h.f.begin({}),null);
  const {a,b}=await pending(h);
  assert.equal(a.options.rp.id,rpID);
  assert.equal(a.options.authenticatorSelection.residentKey,'required');
  assert.equal(a.options.authenticatorSelection.userVerification,'required');
  assert.notEqual(a.options.challenge,b.options.challenge);
  assert.notEqual(a.handle,b.handle);
  assert.equal(h.record,null);
  const reply={handle:b.handle,response:assertion(b.options,a.options.user.id)};
  const results=await Promise.all([h.f.prove(h.op,reply),h.f.prove(h.op,reply)]);
  assert.equal(results.filter(x=>x===true).length,1);
  assert.equal(h.attempts,1);assert.equal(h.writes,1);
  assert.equal(h.record.credential.counter,3);
  assert.equal(h.record.credential.userHandle,a.options.user.id);
  assert.equal(h.record.credential.publicKey,cose.toString('base64url'));
  const second=await pending(h);
  assert.equal(await h.f.prove(h.op,{handle:second.b.handle,
    response:assertion(second.b.options,second.a.options.user.id)}),false);
  assert.equal(h.writes,1);
});
test('wrong origin, missing user verification, cross-origin and expired stages fail closed',async()=>{
  const h=harness(),reg=await h.f.begin(h.op);
  assert.equal(await h.f.register(h.op,{handle:reg.handle,
    response:registration(reg.options,{site:'https://else.invalid'})}),null);
  assert.equal(await h.f.register(h.op,{handle:reg.handle,response:registration(reg.options)}),null);
  for(const options of [{flags:1},{crossOrigin:true},{site:'https://else.invalid'},
    {privateKey:generateKeyPairSync('ec',{namedCurve:'prime256v1'}).privateKey}]){
    const {a,b}=await pending(h);
    assert.notEqual(await h.f.prove(h.op,{handle:b.handle,response:assertion(b.options,a.options.user.id,options)}),true);
  }
  const {a,b}=await pending(h);h.now+=120001;
  assert.notEqual(await h.f.prove(h.op,{handle:b.handle,response:assertion(b.options,a.options.user.id)}),true);
  assert.equal(h.record,null);assert.equal(h.attempts,0);
});

const redisServer=process.env.TRADELAB_REDIS_FIXTURE_BINARY;
test('isolated Redis fences a revoked authority and existing enrollment atomically',
  {skip:!redisServer,timeout:15000},async()=>{
  const listener=createServer();
  await new Promise((ok,fail)=>listener.once('error',fail).listen(0,'127.0.0.1',ok));
  const port=String(listener.address().port);await new Promise(ok=>listener.close(ok));
  const password=nonce(),dir=mkdtempSync(join(tmpdir(),'owner-register-redis-'));
  const proc=spawn(redisServer,['--port',port,'--bind','127.0.0.1','--protected-mode','yes','--requirepass',
    password,'--save','','--appendonly','no','--dir',dir],{stdio:'ignore'});
  const exited=new Promise(ok=>{proc.once('close',ok);proc.once('error',ok);});
  async function command(args){
    const {stdout}=await promisify(execFile)(join(dirname(redisServer),'redis-cli'),
      ['-h','127.0.0.1','-p',port,'--json',...args.map(String)],
      {timeout:2000,env:{REDISCLI_AUTH:password}});
    return JSON.parse(stdout);
  }
  try{
    for(let attempt=0;;attempt++){
      try{assert.equal(await command(['PING']),'PONG');break;}
      catch(e){if(attempt===20)throw e;await sleep(50);}
    }
    const pins=fixturePins(),op={},base='tl-preview:{owner-data-v1}:passkey:'+pins.installation;
    const authority=base+':registration-authority';
    await command(['SET',authority,JSON.stringify(privatePasskeyAuthority(pins)),'PX',120000]);
    const store=createPrivatePasskeyEnrollmentStore({...pins,command});
    const f=createPrivatePasskeyRegistrar({store,authorizeOperator:async x=>x===op?pins:null});
    const first=await pending({f,op});
    // Simulate operator revocation even if the in-process adapter briefly
    // presents the earlier authorized identity.
    await command(['DEL',authority]);
    assert.equal(await f.prove(op,{handle:first.b.handle,
      response:assertion(first.b.options,first.a.options.user.id)}),false);
    assert.equal(await command(['GET',base+':enrollment']),null);
    // The second qualified ceremony uses a new authenticated authority epoch.
    pins.authorizationEpoch=nonce();
    await command(['SET',authority,JSON.stringify(privatePasskeyAuthority(pins)),'PX',120000]);
    const aa=await pending({f,op}),bb=await pending({f,op});
    const answers=await Promise.all([aa,bb].map(({a,b})=>f.prove(op,{handle:b.handle,
      response:assertion(b.options,a.options.user.id)})));
    assert.equal(answers.filter(x=>x===true).length,1);
    const runtime=createRedisOwnerPasskeyStore({...pins,origin:'https://fixture.upstash.io',
      token:'synthetic-redis-test-token',fetcher:async(_,{body})=>Response.json({result:await command(JSON.parse(body))})});
    const enrolled=await runtime.readOwner();
    assert.equal(enrolled.owner,pins.owner);
    assert.deepEqual(Buffer.from(enrolled.credential.publicKey),cose);
    assert.deepEqual(new Set(await command(['KEYS','*'])),new Set([authority,base+':enrollment']));
  }finally{proc.kill();await exited;rmSync(dir,{recursive:true,force:true});}
});
