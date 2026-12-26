import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash,generateKeyPairSync,randomBytes,sign} from 'node:crypto';
import {createServer} from 'node:net';
import {execFile,spawn} from 'node:child_process';
import {mkdtempSync,rmSync,readdirSync,readFileSync,writeFileSync,chmodSync} from 'node:fs';
import {pathToFileURL} from 'node:url';
import {packagePrivateOwnerOperator,verifyPrivateOwnerOperator} from './package-private-owner-operator.mjs';
import {tmpdir} from 'node:os';
import {dirname,join} from 'node:path';
import {setTimeout as sleep} from 'node:timers/promises';
import {promisify} from 'node:util';
import {createPrivatePasskeyRegistrar,privatePasskeyAuthority} from './owner-passkey-enroll.mjs';
import {createPrivatePasskeyEnrollmentStore,ownerRegistrationBinding,ownerRegistrationKey} from './owner-passkey-enroll-store.mjs';
import {createPrivatePasskeyCustody} from './owner-passkey-custody.mjs';
import {initialAdmission} from './private-registration/initial-admission.mjs';
import {previewRegistrationPorts} from './private-registration/preview-runtime.mjs';
import {createReadLeaseVault} from '../preview-ctrader-host/read-data/read-lease.mjs';
import {createOwnerPasskeyProof} from '../preview-ctrader-host/read-data/owner-passkey-proof.mjs';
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
function authenticator(flags,count,domain=rpID){
  const bytes=Buffer.alloc(37);sha(domain).copy(bytes);bytes[32]=flags;bytes.writeUInt32BE(count,33);return bytes;
}
function registration(options,{site=origin,flags=0x45,domain=rpID}={}){
  const ad=Buffer.concat([authenticator(flags,0,domain),Buffer.alloc(16),Buffer.from([0,rawId.length]),rawId,cose]);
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
const inventoryFixture=async (_operator,target)=>({...target,state:'verified_no_prior_enrollment',
  issued:Date.now()-1000,expires:Date.now()+100000});
function harness(){
  const h={now:10000,active:true,record:null,writes:0,attempts:0};
  const op={},pins=fixturePins(),stages=new Map();
  const store={async save(i,id,value,max){
    assert.equal(i,pins.installation);assert.match(id,/^[a-f0-9]{64}$/);assert.ok(max>0&&max<=120000);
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
  const wrong=await h.f.begin(h.op);
  assert.equal(await h.f.register(h.op,{handle:wrong.handle,
    response:registration(wrong.options,{domain:'wrong.invalid'})}),null);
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
async function withRedis(witness){
  const listener=createServer();
  await new Promise((ok,fail)=>listener.once('error',fail).listen(0,'127.0.0.1',ok));
  const port=String(listener.address().port);await new Promise(ok=>listener.close(ok));
  const password=nonce(),dir=mkdtempSync(join(tmpdir(),'owner-register-redis-'));
  const proc=spawn(redisServer,['--port',port,'--bind','127.0.0.1','--protected-mode','yes','--requirepass',
    password,'--save','','--appendonly','no','--dir',dir],{stdio:'ignore'});
  const exited=new Promise(ok=>{proc.once('close',ok);proc.once('error',ok);});
  async function command(args,user=null,pass=password){
    const {stdout}=await promisify(execFile)(join(dirname(redisServer),'redis-cli'),
      ['-h','127.0.0.1','-p',port,'--json',...(user?['--user',user]:[]),...args.map(String)],
      {timeout:2000,env:{REDISCLI_AUTH:pass}});
    if(stdout.includes('NOPERM'))throw Error('denied');
    return JSON.parse(stdout);
  }
  try{
    for(let attempt=0;;attempt++){
      try{assert.equal(await command(['PING']),'PONG');break;}
      catch(e){if(attempt===20)throw e;await sleep(50);}
    }
    await witness(command);
  }finally{proc.kill();await exited;rmSync(dir,{recursive:true,force:true});}
}

test('isolated Redis fences a revoked authority and existing enrollment atomically',
  {skip:!redisServer,timeout:15000},()=>withRedis(async command=>{
    const folder=mkdtempSync(join(tmpdir(),'tl-operator-closure-'));
    try {
    const out=join(folder,'operator');
    packagePrivateOwnerOperator(out);
    verifyPrivateOwnerOperator(out);
    chmodSync(out,0o755);
    assert.throws(()=>verifyPrivateOwnerOperator(out),/private_operator_output_permissions/);
    chmodSync(out,0o700);
    const extra=join(out,'config.json');
    writeFileSync(extra,'{}');
    assert.throws(()=>verifyPrivateOwnerOperator(out),/private_passkey_output_mismatch/);
    rmSync(extra);
    const custodyFile=join(out,'scripts','owner-passkey-custody.mjs');
    const original=readFileSync(custodyFile);
    writeFileSync(custodyFile,Buffer.concat([original,Buffer.from(' ')]));
    assert.throws(()=>verifyPrivateOwnerOperator(out),/private_passkey_output_mismatch/);
    writeFileSync(custodyFile,original);
    verifyPrivateOwnerOperator(out);
    assert.deepEqual(readdirSync(out).sort(),['node_modules','preview-ctrader-host','scripts']);
    assert.deepEqual(readdirSync(join(out,'scripts')).sort(),[
      'owner-passkey-custody.mjs','owner-passkey-enroll-store.mjs','owner-passkey-enroll.mjs',
    ]);
    assert.throws(()=>packagePrivateOwnerOperator(out),{code:'EEXIST'});
    async function load(name){
      return import(pathToFileURL(join(out,'scripts',name+'.mjs')));
    }
    const {createPrivatePasskeyCustody}=await load('owner-passkey-custody');
    const {createPrivatePasskeyEnrollmentStore}=await load('owner-passkey-enroll-store');
    const {createPrivatePasskeyRegistrar}=await load('owner-passkey-enroll');
    const pins=fixturePins(),op={},base='tl-preview:{owner-data-v1}:passkey:'+pins.installation;
    const authority=base+':registration-authority';
    const sessionId=nonce();
    const store=createPrivatePasskeyEnrollmentStore({...pins,command,sessionId});
    const custody=createPrivatePasskeyCustody({pins:{...pins,origin},command,sessionId,
      verifyOwnerInventory:inventoryFixture,authorizeCustodian:async x=>x===op,
      verifyRelease:async()=>true});
    await custody.arm(op,{expectedRevision:0,operationId:nonce()});
    let admitted=await custody.registrationAuthority(op);
    const f=createPrivatePasskeyRegistrar({store,authorizeOperator:async x=>x===op?admitted:null});
    const first=await pending({f,op});
    // Simulate operator revocation even if the in-process adapter briefly
    // presents the earlier authorized identity.
    await command(['DEL',authority]);
    assert.equal(await f.prove(op,{handle:first.b.handle,
      response:assertion(first.b.options,first.a.options.user.id)}),false);
    assert.equal(await command(['GET',base+':enrollment']),null);
    // The second qualified ceremony uses a new authenticated authority epoch.
    await custody.arm(op,{expectedRevision:1,operationId:nonce()});
    admitted=await custody.registrationAuthority(op);
    const aa=await pending({f,op}),bb=await pending({f,op});
    const answers=await Promise.all([aa,bb].map(({a,b})=>f.prove(op,{handle:b.handle,
      response:assertion(b.options,a.options.user.id)})));
    assert.equal(answers.filter(x=>x===true).length,1);
    const runtime=createRedisOwnerPasskeyStore({...pins,origin:'https://fixture.upstash.io',
      token:'synthetic-redis-test-token',fetcher:async(_,{body})=>Response.json({result:await command(JSON.parse(body))})});
    const enrolled=await runtime.readOwner();
    assert.equal(enrolled.owner,pins.owner);
    assert.deepEqual(Buffer.from(enrolled.credential.publicKey),cose);
    assert.deepEqual(new Set(await command(['KEYS','*'])),new Set([base+':enrollment',base+':custody',ownerRegistrationKey(pins.owner)]));
    // Continue the same privately enrolled credential into the runtime. No
    // manually seeded credential, synthetic account discovery, or hosted calls.
    const proof=createOwnerPasskeyProof({store:runtime});
    const challenge=nonce();
    const verification=await proof.begin(challenge);
    assert.ok(verification);
    const verified=await proof.finish(verification.browser,
      assertion(verification.options,enrolled.credential.userHandle,{count:4}));
    assert.equal(verified?.appChallenge,challenge);
    assert.equal(verified?.account,pins.account);
    const waiting=await proof.begin(nonce());
    assert.ok(waiting);
    assert.deepEqual(await custody.retire(op,{expectedRevision:2,operationId:nonce()}),
      {phase:'retired',revision:3,repeated:false});
    assert.equal(await proof.consumeProof(verified),null,'retirement blocks a completed proof not yet consumed');
    assert.equal(await proof.finish(waiting.browser,
      assertion(waiting.options,enrolled.credential.userHandle,{count:5})),null);
    assert.equal(await proof.begin(nonce()),null);
    assert.equal(await runtime.readOwner(),null);
    assert.equal(JSON.parse(await command(['GET',base+':enrollment'])).retired,true);
    assert.deepEqual(new Set(await command(['KEYS','*'])),new Set([base+':enrollment',base+':custody',ownerRegistrationKey(pins.owner)]));
    }finally{rmSync(folder,{recursive:true,force:true});}
}));

test('private custody pins origin/operator, bounds initial enrollment, and retires permanently',
  {skip:!redisServer,timeout:15000},()=>withRedis(async command=>{
  const request=(expectedRevision,operationId=nonce())=>({expectedRevision,operationId});
  const op={},sessionId=nonce(),configure=(pins,verified=true)=>createPrivatePasskeyCustody({
    sessionId,verifyOwnerInventory:inventoryFixture,
    pins:{...pins,origin},command,authorizeCustodian:async candidate=>candidate===op,
    verifyRelease:async()=>verified,
  });
  const keys=pins=>{
    const base='tl-preview:{owner-data-v1}:passkey:'+pins.installation;
    return {auth:base+':registration-authority',enrollment:base+':enrollment',custody:base+':custody'};
  };
  const storeFor=pins=>createPrivatePasskeyEnrollmentStore({...pins,command,sessionId});
  const runtimeFor=pins=>createRedisOwnerPasskeyStore({...pins,origin:'https://fixture.upstash.io',
    token:'synthetic-redis-test-token',fetcher:async(_,{body})=>Response.json({result:await command(JSON.parse(body))})});
  const registrarFor=(pins,custody)=>createPrivatePasskeyRegistrar({store:storeFor(pins),
    authorizeOperator:(candidate,signal)=>custody.registrationAuthority(candidate,signal)});
  function proof(f,{a,b}){
    return f.prove(op,{handle:b.handle,response:assertion(b.options,a.options.user.id)});
  }

  const noCustody=fixturePins(), k0=keys(noCustody);
  const loneAuthority=privatePasskeyAuthority(noCustody);
  await command(['SET',k0.auth,JSON.stringify(loneAuthority),'PX',120000]);
  const mockRecord={owner:noCustody.owner,account:noCustody.account,demo:true,permission:'SCOPE_VIEW',
    enabled:true,revision:1,epoch:nonce(),credential:{id,counter:3,userHandle:nonce(),publicKey:cose.toString('base64url')}};
  assert.equal(await storeFor(noCustody).installInitial({authority:loneAuthority,record:mockRecord,
    expires:Date.now()+10000}),false);
  assert.equal(await command(['GET',k0.enrollment]),null);

  const pins=fixturePins(),k=keys(pins),custody=configure(pins),first=request(0);
  assert.throws(()=>createPrivatePasskeyCustody({pins:{...pins,origin:'https://another.invalid'},
    command,authorizeCustodian:async()=>true,verifyRelease:async()=>true}),/custody_config/);
  assert.equal(await custody.arm({},first),null);
  assert.equal(await configure(pins,false).arm(op,first),null);
  assert.equal(await command(['GET',k.custody]),null);
  const arm=await custody.arm(op,first);
  assert.deepEqual(arm,{phase:'armed',revision:1,repeated:false});
  const auth1=await custody.registrationAuthority(op);
  const expiry=await command(['PEXPIRETIME',k.auth]);
  assert.ok(expiry>Date.now());
  assert.deepEqual(await custody.arm(op,first),{...arm,repeated:true});
  assert.equal(await command(['PEXPIRETIME',k.auth]),expiry);
  assert.equal(await custody.retire(op,request(1,first.operationId)),null);
  assert.equal(await custody.arm(op,request(0)),null);
  await command(['PEXPIREAT',k.auth,Date.now()-2000]);
  assert.equal(await custody.registrationAuthority(op),null);
  assert.deepEqual(await custody.arm(op,first),{...arm,repeated:true});
  assert.equal(await command(['GET',k.auth]),null);
  assert.equal((await custody.arm(op,request(1))).revision,2);
  assert.notEqual((await custody.registrationAuthority(op)).authorizationEpoch,auth1.authorizationEpoch);

  const before=registrarFor(pins,custody);
  const pendingBefore=await pending({f:before,op});
  const retired=await custody.retire(op,request(2));
  assert.deepEqual(retired,{phase:'retired',revision:3,repeated:false});
  assert.equal(await custody.registrationAuthority(op),null);
  assert.equal(await command(['GET',k.auth]),null);
  assert.equal(JSON.parse(await command(['GET',k.enrollment])).retired,true);
  assert.equal(await command(['PTTL',k.enrollment]),-1);
  assert.notEqual(await proof(before,pendingBefore),true);
  assert.equal(await custody.arm(op,request(3)),null);

  const other={...fixturePins(),owner:'other-owner'},c2=configure(other),k2=keys(other),r2=request(0);
  await c2.arm(op,r2);
  const old=await c2.registrationAuthority(op);
  const f2=registrarFor(other,c2),p2=await pending({f:f2,op});
  assert.equal(await proof(f2,p2),true);
  const runtime=runtimeFor(other),previous=await runtime.readOwner();
  assert.equal(previous.credential.counter,3);
  assert.equal(await c2.arm(op,request(1)),null);
  assert.equal(await command(['GET',k2.auth]),null);
  assert.equal(await f2.begin(op),null);
  // Older deployments retained the authority until expiry.
  await command(['SET',k2.auth,JSON.stringify(old),'PX',120000]);
  assert.equal(await f2.begin(op),null);
  assert.equal(await c2.retire({},request(1)),null);
  assert.equal((await c2.retire(op,request(1))).phase,'retired');
  assert.equal(await runtime.readOwner(),null);
  assert.equal(await runtime.commitVerified({epoch:previous.epoch,revision:previous.revision,
    owner:previous.owner,account:previous.account,credentialId:previous.credential.id,
    counter:previous.credential.counter,nextCounter:4,expires:Date.now()+10000}),false);
  const stale={...previous,credential:{...previous.credential,publicKey:cose.toString('base64url')}};
  assert.equal(await storeFor(other).installInitial({authority:old,record:stale,expires:Date.now()+10000}),false);

  // Both operations may race; even if install wins first, the only terminal
  // state after successful retirement is the durable disabled tombstone.
  const third={...fixturePins(),owner:'third-owner'},c3=configure(third),k3=keys(third);
  await c3.arm(op,request(0));
  const f3=registrarFor(third,c3),p3=await pending({f:f3,op});
  const [ , retiredThird]=await Promise.all([proof(f3,p3),c3.retire(op,request(1))]);
  assert.equal(retiredThird.phase,'retired');
  assert.equal(await command(['GET',k3.auth]),null);
  assert.equal(await runtimeFor(third).readOwner(),null);
  assert.equal(JSON.parse(await command(['GET',k3.enrollment])).enabled,false);
}));

test('isolated Preview B restores a sealed synthetic lease without touching legacy Redis',
  {skip:!redisServer,timeout:30000},()=>withRedis(async command=>{
  const {name,provision,restore,previewVault}=await import('./preview-vault-b.mjs');
  const {publicKey,privateKey}=generateKeyPairSync('rsa',{modulusLength:3072});
  const pinnedFingerprint=createHash('sha256').update(publicKey.export({type:'spki',format:'der'})).digest('hex');
  let backup,installed;
  const ports={recipient:publicKey,pinnedFingerprint,inventory:async()=> 'checked_no_recoverable_lease',
    saveExclusive:async data=>{if(backup)return false;backup=data;return true;},
    createExclusive:async(field,key)=>{
      assert.equal(field,name);if(installed)return false;
      installed=key.toString('base64');return true;
    }};
  await assert.rejects(provision({...ports,inventory:async()=> 'unknown'}),/inventory_required/);
  assert.equal(backup,undefined);
  assert.equal(await provision(ports),true);
  await assert.rejects(provision(ports),/backup_required/);
  const env={VERCEL_ENV:'preview',VERCEL_PROJECT_ID:'prj_5IwFEeLP9unCEBYWaKXcFvaGfbgm',
    TL_EP39_PREVIEW_B_REDIS_URL:'https://fixture.upstash.io',
    TL_EP39_PREVIEW_B_REDIS_TOKEN:'fixture-local-redis-only',[name]:installed};
  env.KV_REST_API_URL=env.TL_EP39_PREVIEW_B_REDIS_URL;
  assert.throws(()=>previewVault(env,{}),/preview_only/);
  env.TL_EP39_PREVIEW_B_STORAGE='shared-restricted';
  assert.throws(()=>previewVault({...env,KV_REST_API_TOKEN:env.TL_EP39_PREVIEW_B_REDIS_TOKEN},{}),/preview_only/);
  const pass=nonce();
  assert.equal(await command(['ACL','SETUSER','previewb','on','>'+pass,
    '~tl-preview:ep39-b:demo-view-vault:*','+get','+set']),'OK');
  const limited=args=>command(args,'previewb',pass);
  const runtime={attest:async()=>({permissionScope:0,accounts:[{accountId:'7',isLive:false}]}),
    refresh:async()=>{throw Error('no_rotation')},
    fetcher:async(_,{body})=>{
      const args=JSON.parse(body);
      assert.ok(['GET','SET'].includes(args[0]));
      assert.match(args[1],/^tl-preview:ep39-b:demo-view-vault:/);
      return Response.json({result:await limited(args)});
    }};
  assert.throws(()=>previewVault({...env,VERCEL_ENV:'production'},runtime),/preview_only/);
  const {sessionId:id}=await previewVault(env,runtime).admit({accountId:'7',
    grant:{access:'fixture-access',refresh:'fixture-refresh',until:Date.now()+180000}});
  const {probeReadScope}=await import('../ep39-preview/vault-check.mjs');
  assert.equal(await probeReadScope(env,async(_,{body})=>{
    try{return Response.json({result:await limited(JSON.parse(body))});}
    catch(e){if(e.message!=='denied')throw e;return Response.json({error:'NOPERM'},{status:403});}
  }),'get_scope_verified');
  const old='tl-preview:demo-view-vault:'+id;
  await command(['SET',old,'legacy-marker']);
  await assert.rejects(limited(['GET',old]),/denied/);
  await assert.rejects(limited(['SET',old,'forbidden']),/denied/);
  await assert.rejects(limited(['EVAL','return redis.call("GET",KEYS[1])',1,old]),/denied/);
  const row=await command(['GET','tl-preview:ep39-b:demo-view-vault:'+id]);
  assert.ok(row&&!row.includes('fixture-'));
  await assert.rejects(previewVault({...env,[name]:randomBytes(32).toString('base64')},runtime)
    .use(id,()=>true),/vault_corrupt/);
  const check=backup.check;
  assert.throws(()=>restore({...backup,wrapped:'broken'},privateKey,check));
  const recovered=restore(JSON.parse(JSON.stringify(backup)),privateKey,check);
  const reopened=previewVault({...env,[name]:recovered.toString('base64')},runtime);
  recovered.fill(0);
  assert.equal(await reopened.use(id,({access})=>access==='fixture-access'),true);
  const key='tl-preview:ep39-b:demo-view-vault:'+id;
  const wrong=previewVault({...env,[name]:randomBytes(32).toString('base64')},runtime);
  await assert.rejects(wrong.revoke(id),/vault_corrupt/);
  assert.equal(await limited(['GET',key]),row);
  // Redis before 8.4 cannot execute IFEQ. Assert fail-closed semantics there.
  const version=(await promisify(execFile)(redisServer,['--version'])).stdout.match(/v=(\d+)\.(\d+)/);
  const supports=Number(version[1])>8||(Number(version[1])===8&&Number(version[2])>=4);
  if(supports){
    assert.equal(await reopened.revoke(id),true);
    await assert.rejects(previewVault(env,runtime).active(id),/reauthorization_required/);
  }else{
    await assert.rejects(reopened.revoke(id),/vault_store_unavailable/);
    assert.equal(await limited(['GET',key]),row);
  }
  assert.ok(await command(['PTTL',key])>0);
  // Bound only the disposable record lifetime in this private loopback fixture.
  assert.equal(await command(['PEXPIRE',key,100]),1);
  await sleep(200);
  await assert.rejects(previewVault(env,runtime).active(id),/session_missing/);
  assert.equal(await command(['GET',old]),'legacy-marker');
}));

test('a registration delayed by 119 seconds leaves one second to prove possession',async()=>{
  const h=harness(),a=await h.f.begin(h.op);
  h.now+=119000;
  const b=await h.f.register(h.op,{handle:a.handle,response:registration(a.options)});
  assert.equal(b.options.timeout,1000);
  h.now+=1000;
  assert.equal(await h.f.prove(h.op,{handle:b.handle,response:assertion(b.options,a.options.user.id)}),null);
  assert.equal(h.attempts,0);
});

// Offline fixtures. No installation/owner verifier is mounted in the gateway.
async function privateScenario(){
  const pins={...fixturePins(),release:'b80486f9cf147aefc411a05a4ff90e6ac213d627'};
  const sessionId=nonce(),appChallenge=nonce(),operator={};
  const browserDigest=sha(sessionId).toString('base64url'),db=new Map();
  const h={clock:10000,attempts:0,installed:false,mode:'initial_reserved',leasePresent:true,
    subject:{origin,owner:pins.owner,sessionId,operator,intent:'first_enrollment',expires:75000},
    expires:90000,phone:{},scope:'SCOPE_VIEW',isLive:false,stored:[]};
  const now=()=>h.clock;
  const grants=new Map();
  const lease=createReadLeaseVault({key:randomBytes(32),now,
    store:{read:async id=>h.leasePresent?grants.get(id):null,compareAndSet:async(id,old,row)=>{
      if((grants.get(id)??null)!==old)return false;
      grants.set(id,row);return true;
    }},
    attest:async()=>({permissionScope:h.scope,accounts:[{isLive:h.isLive,accountId:String(pins.account)}]}),
    refresh:()=>assert.fail('no refresh allowed')});
  const {sessionId:leaseId}=await lease.admit({accountId:String(pins.account),
    grant:{access:nonce(),refresh:nonce(),until:130000}});
  const ports={authority:pins,sessionId,leaseId,now,
    async stageCommand([op,key,value,guard,arg]){
      if(op==='GET')return db.get(key)??null;
      assert.equal(op,'SET');
      if(guard==='NX'&&db.has(key))return null;
      if(guard==='IFEQ'&&db.get(key)!==arg)return null;
      h.stored.push(value);db.set(key,value);return 'OK';
    },
    custody:{registrationAuthority:async op=>op===operator&&!h.installed?pins:null,
      registrationReservation:async op=>op===operator&&!h.installed?
        {...pins,state:h.mode,browserDigest,expires:h.expires}:null},
    authenticateOwner:async()=>({...h.subject}),
    async verifyInstallation(expected){
      return h.phone&&{...expected,expires:h.expires,...h.phone};
    },
    market:{verifiedAccessWindow:lease.verifiedAccessWindow},
    store:{async installInitial({expires}){
      h.attempts++;
      if(h.installed||expires<=now())return false;
      h.committedUntil=expires;
      h.installed=true;
      if(h.drop)throw Error('synthetic transport loss');
      return true;
    }},
  };
  const ticket=await initialAdmission(ports).issue({});
  assert.ok(ticket);
  async function post(step,body={},bound=ticket,challenge=appChallenge){
    const handler=initialAdmission(ports).registration(bound,challenge);
    const res=await handler(new Request(origin+'/auth/ctrader/preview34/private-registration/'+step,
      {method:'POST',headers:{origin,'sec-fetch-site':'same-origin','content-type':'application/json'},
        body:JSON.stringify(body)}));
    if(res.status===200)return res.json();
    assert.equal(res.status,403);assert.deepEqual(await res.json(),{error:'unavailable'});return null;
  }
  return Object.assign(h,{post,ticket,ports,pins,sessionId,appChallenge,leaseId,db});
}

test('private bootstrap consumes one epoch and caps every stage and commit at the earliest deadline',async()=>{
  const h=await privateScenario();
  assert.equal(await initialAdmission(h.ports).issue({}),null);
  assert.equal(await h.post('begin',{}, {...h.ticket,nonce:nonce()}),null);
  const starts=await Promise.all([h.post('begin'),h.post('begin')]);
  const a=starts.find(Boolean);assert.ok(a&&starts.includes(null));
  assert.equal(a.options.timeout,60000);
  h.clock+=20000;
  h.subject.expires=110000;
  h.phone.expires=36000;
  const b=await h.post('register',{handle:a.handle,response:registration(a.options)});
  assert.equal(b.options.timeout,6000);
  h.phone.expires=120000;
  const proof={handle:b.handle,response:assertion(b.options,a.options.user.id)};
  const race=await Promise.all([h.post('prove',proof),h.post('prove',proof)]);
  assert.equal(race.filter(Boolean).length,1);
  assert.equal(h.committedUntil,36000);assert.equal(h.attempts,1);
  assert.equal(await h.post('begin'),null);
  for(const field of [h.sessionId,h.leaseId,h.pins.owner,h.pins.authorizationEpoch,
    h.pins.installation,h.ticket.nonce,h.appChallenge])
    assert.ok(!JSON.stringify(h.stored).includes(field),'no raw binding or account in identity rows');
});

test('unverified inventory, changed package, browser, device, missing lease, trade or live all fail closed',async()=>{
  const h=await privateScenario();
  for(const mode of ['retired','already_enrolled','unknown']){
    h.mode=mode;assert.equal(await h.post('begin'),null);
  }
  h.mode='initial_reserved';
  for(const phone of [null,{nonce:nonce()},{installation:nonce()},{browserDigest:nonce()},
    {packageName:'different'},{signer:'different'},{versionCode:1},{source:'a'.repeat(40)},
    {appChallenge:nonce()},{expires:10000}]){
    h.phone=phone;assert.equal(await h.post('begin'),null);
  }
  h.phone={};
  for(const [key,wrong] of [['scope','SCOPE_TRADE'],['isLive',true],['leasePresent',false]]){
    const valid=h[key];h[key]=wrong;assert.equal(await h.post('begin'),null);h[key]=valid;
  }
  assert.equal(await h.post('begin',{ownerVerified:true,installationVerified:true,demoVerified:true}),null);
  assert.equal(h.attempts,0);
  const start=await h.post('begin');
  h.clock=h.ticket.expires;
  assert.equal(await h.post('register',{handle:start.handle,response:registration(start.options)}),null);
  assert.equal(h.attempts,0);
});

test('revocation before proof or lost final acknowledgement cannot restart enrollment',async()=>{
  for(const loss of [false,true]){
    const h=await privateScenario(),a=await h.post('begin');
    const b=await h.post('register',{handle:a.handle,response:registration(a.options)});
    h.drop=loss;
    if(!loss)h.mode='retired';
    const body={handle:b.handle,response:assertion(b.options,a.options.user.id)};
    assert.equal(await h.post('prove',body),null);
    assert.equal(await h.post('prove',body),null);
    assert.equal(await h.post('begin'),null);
    assert.equal(h.attempts,loss?1:0);
  }
});

test('private read-back confirms only the exact pristine enrollment and performs no write',async()=>{
  const h=harness(),{a,b}=await pending(h);
  assert.equal(await h.f.prove(h.op,{handle:b.handle,response:assertion(b.options,a.options.user.id)}),true);
  const {authorizationEpoch,...pins}=h.pins,question={handle:b.handle,authorizationEpoch};
  const custodyState={schema:1,pins:{origin,owner:pins.owner,account:pins.account,release:pins.release,
    installation:pins.installation,demo:true,permission:'SCOPE_VIEW'},revision:1,phase:'armed',
    epoch:authorizationEpoch,operation:nonce()};
  const original=JSON.stringify(h.record);
  assert.ok(!original.includes(b.handle));
  const marker=JSON.stringify({state:'enrolled',binding:ownerRegistrationBinding(h.pins)});
  let rows=[JSON.stringify(custodyState),null,original,marker],reads=0,writes=0;
  const custody=createPrivatePasskeyCustody({pins:{...pins,origin},
    authorizeCustodian:async(op,action)=>op===h.op&&action==='reconcile',verifyRelease:async()=>true,
    async command([op,...keys]){
      if(op!=='MGET'||keys.length!==4){writes++;throw Error('unexpected');}
      reads++;
      if(!rows)throw Error('lost reply');
      return rows;
    }});
  assert.equal(await custody.reconcileInitial({},question),'unconfirmed');
  assert.equal(reads,0);
  assert.equal(await custody.reconcileInitial(h.op,question),'confirmed_initial_commit');
  assert.equal(await custody.reconcileInitial(h.op,{...question,handle:nonce()}),'unconfirmed');
  assert.equal(await custody.reconcileInitial(h.op,{...question,authorizationEpoch:nonce()}),'unconfirmed');
  const [valid]=rows;
  for(const altered of [
    [valid,null,JSON.stringify({...h.record,epoch:nonce()})],
    [valid,null,JSON.stringify({...h.record,revision:2})],
    [valid,null,JSON.stringify({...h.record,enabled:false})],
    [valid,null,JSON.stringify({...h.record,account:77})],
    [JSON.stringify({...custodyState,phase:'retired'}),null,original],
    [valid,null,original,null],[valid,null,original,'{}'],
    [valid,null,'bad'],[valid,null,null],[valid,'still armed',original],[valid],null,
  ]){
    rows=altered?.length===3?[...altered,marker]:altered;
    assert.equal(await custody.reconcileInitial(h.op,question),'unconfirmed');
  }
  assert.equal(writes,0);
});

test('absent custody is not proof of a new owner, and incomplete or stale inventory cannot arm',async()=>{
  const op={},pins={...fixturePins(),origin},sessionId=nonce(),operationId=nonce();
  let writes=0,issued=10000;
  const cfg={pins,sessionId,authorizeCustodian:async candidate=>candidate===op,verifyRelease:async()=>true,
    now:()=>issued,async command([action]){if(action==='GET')return null;writes++;return 1;}};
  const request={expectedRevision:0,operationId};
  assert.equal(await createPrivatePasskeyCustody(cfg).arm(op,request),null);
  assert.equal(await createPrivatePasskeyCustody({...cfg,sessionId:undefined,
    verifyOwnerInventory:inventoryFixture}).arm(op,request),null);
  for(const wrong of [null,{state:'unknown'},{state:'already_enrolled'},{owner:'another-owner'},
    {operationId:nonce()},{browserDigest:nonce()},{installation:nonce()},{account:43},
    {origin:'https://wrong.invalid'},{release:'b'.repeat(40)},{demo:false},{permission:'SCOPE_TRADE'},
    {issued:issued+1},{expires:issued},{expires:issued+120001},{issued:1.1},{issued:undefined}]){
    const custody=createPrivatePasskeyCustody({...cfg,verifyOwnerInventory:async (candidate,target)=>{
      assert.equal(candidate,op);
      assert.equal(target.operationId,operationId);
      assert.equal(target.browserDigest,sha(sessionId).toString('base64url'));
      return wrong&&{...target,state:'verified_no_prior_enrollment',issued,expires:issued+30000,...wrong};
    }});
    assert.equal(await custody.arm(op,request),null);
  }
  assert.equal(writes,0);
  assert.match(ownerRegistrationKey(pins.owner),/^tl-preview:\{owner-data-v1\}:passkey:owner:[0-9a-f]{64}$/);
  assert.notEqual(ownerRegistrationKey(pins.owner),ownerRegistrationKey('different'));
});

test('one durable owner reservation across installations, accounts and browsers survives lost arm and retirement',
  {skip:!redisServer,timeout:15000},()=>withRedis(async command=>{
  const op={},request=(expectedRevision=0)=>({expectedRevision,operationId:nonce()});
  function lane(pins,sessionId=nonce(),changes={}){
    const config={pins:{...pins,origin},sessionId,command,verifyOwnerInventory:inventoryFixture,
      authorizeCustodian:async candidate=>candidate===op,verifyRelease:async()=>true,...changes};
    return {pins,sessionId,custody:createPrivatePasskeyCustody(config)};
  }
  const a=lane(fixturePins()),b=lane({...fixturePins(),account:43,release:'b'.repeat(40)});
  const candidates=[a,b],attempts=[request(),request()];
  const results=await Promise.all(candidates.map((candidate,i)=>candidate.custody.arm(op,attempts[i])));
  assert.equal(results.filter(Boolean).length,1);
  const index=results.findIndex(Boolean),winner=candidates[index],other=candidates[1-index];
  const {pins,sessionId,custody}=winner,slot=ownerRegistrationKey(pins.owner);
  const read=async()=>JSON.parse(await command(['GET',slot]));
  const same=lane(pins,sessionId).custody;
  assert.deepEqual(await same.arm(op,attempts[index]),{phase:'armed',revision:1,repeated:true});
  assert.equal(await same.arm(op,request(1)),null);
  assert.equal(await other.custody.registrationAuthority(op),null);
  assert.equal(await lane(pins).custody.registrationAuthority(op),null);
  const authority=await custody.registrationAuthority(op);
  assert.ok(authority);
  const assigned=await custody.registrationReservation(op);
  assert.equal(assigned.browserDigest,sha(sessionId).toString('base64url'));
  assert.deepEqual(await read(),{state:'initial_reserved',binding:ownerRegistrationBinding(authority),
    browserDigest:assigned.browserDigest,expires:assigned.expires});
  assert.equal(await command(['PTTL',slot]),-1);
  async function enroll(browser){
    const store=createPrivatePasskeyEnrollmentStore({...pins,sessionId:browser,command});
    const f=createPrivatePasskeyRegistrar({store,authorizeOperator:async()=>authority});
    const {a,b}=await pending({f,op});
    return f.prove(op,{handle:b.handle,response:assertion(b.options,a.options.user.id)});
  }
  // Use a stale pinned authority at final CAS. Only the enrolled browser may commit.
  assert.equal(await enroll(nonce()),false);
  assert.equal((await read()).state,'initial_reserved');
  assert.equal(await enroll(sessionId),true);
  assert.deepEqual(await read(),{state:'enrolled',binding:ownerRegistrationBinding(authority)});
  assert.equal(await other.custody.arm(op,request()),null);
  assert.equal((await custody.retire(op,request(1))).phase,'retired');
  assert.equal((await read()).state,'retired');
  assert.equal(await command(['PTTL',slot]),-1);
  assert.equal(await other.custody.arm(op,request()),null);

  const stale=Date.now()-1000000,past=lane({...fixturePins(),owner:'stale-owner'},nonce(),{
    now:()=>stale,verifyOwnerInventory:async (_,target)=>({...target,state:'verified_no_prior_enrollment',
      issued:stale-10,expires:stale+10000}),
  });
  assert.equal(await past.custody.arm(op,request()),null,'Redis TIME overrides the stale application clock');
  assert.equal(await command(['GET',ownerRegistrationKey(past.pins.owner)]),null);
  const lostRequest=request(),lost=lane({...fixturePins(),owner:'lost-owner'},nonce(),{
    async command(args){
      const reply=await command(args);
      if(args[0]==='EVAL')throw Error('synthetic lost arm acknowledgement');
      return reply;
    },
  });
  await assert.rejects(lost.custody.arm(op,lostRequest),/synthetic lost arm/);
  assert.equal((await lane(lost.pins,lost.sessionId).custody.arm(op,lostRequest)).repeated,true);
  assert.equal(await lane({...fixturePins(),owner:'lost-owner'}).custody.arm(op,request()),null);
}));

test('legacy enrollments remain readable without an owner marker and cannot be re-enrolled',
  {skip:!redisServer,timeout:15000},()=>withRedis(async command=>{
  const h=harness(),{a,b}=await pending(h);
  assert.equal(await h.f.prove(h.op,{handle:b.handle,response:assertion(b.options,a.options.user.id)}),true);
  const legacy='tl-preview:{owner-data-v1}:passkey:'+h.pins.installation+':enrollment';
  assert.equal(await command(['SET',legacy,JSON.stringify(h.record),'NX']),'OK');
  const runtime=createRedisOwnerPasskeyStore({...h.pins,origin:'https://fixture.upstash.io',
    token:'synthetic-redis-test-token',fetcher:async(_,{body})=>Response.json({result:await command(JSON.parse(body))})});
  assert.equal((await runtime.readOwner()).owner,h.pins.owner);
  const configure=(pins,verifyOwnerInventory)=>createPrivatePasskeyCustody({
    pins:{...pins,origin},command,sessionId:nonce(),authorizeCustodian:async op=>op===h.op,
    verifyRelease:async()=>true,verifyOwnerInventory});
  const request={expectedRevision:0,operationId:nonce()};
  assert.equal(await configure(h.pins,inventoryFixture).arm(h.op,request),null);
  const old=async (op,target)=>({...await inventoryFixture(op,target),state:'already_enrolled'});
  assert.equal(await configure(fixturePins(),old).arm(h.op,request),null);
  assert.equal(await command(['GET',ownerRegistrationKey(h.pins.owner)]),null);
  assert.equal(await command(['GET',legacy]),JSON.stringify(h.record));
}));

test('a different attested lease generation cannot finish the same ceremony, even within one request',async()=>{
  for(const swappedAt of [2,3,4,5]){
    const h=await privateScenario(),market=h.ports.market,verify=market.verifiedAccessWindow;
    let checks=0;
    const different=nonce();
    market.verifiedAccessWindow=async(...args)=>{
      const current=await verify(...args);
      return ++checks>=swappedAt?{...current,version:different}:current;
    };
    const a=await h.post('begin');
    const b=await h.post('register',{handle:a.handle,response:registration(a.options)});
    if(swappedAt<=3)assert.equal(b,null);
    else assert.equal(await h.post('prove',{handle:b.handle,response:assertion(b.options,a.options.user.id)}),null);
    assert.equal(h.attempts,0);
  }
});

test('safe access deadline precedes the owner deadline and blocks a still-valid WebAuthn response',async()=>{
  const h=await privateScenario(),a=await h.post('begin');
  h.clock=70000;
  assert.ok(h.clock<h.subject.expires);
  assert.equal(await h.post('register',{handle:a.handle,response:registration(a.options)}),null);
  assert.equal(h.attempts,0);
});

test('private admission rejects a custody release different from the verified product',async()=>{
  const h=await privateScenario();
  assert.throws(()=>initialAdmission({...h.ports,authority:{...h.pins,release:'f'.repeat(40)}}),
    /initial_admission_config/);
});

test('a modified identity row cannot change even a still-valid expiry or counter',async()=>{
  for(const phase of ['register','prove']){
    const h=await privateScenario(),a=await h.post('begin');
    const confirm={handle:a.handle,response:registration(a.options)};
    const b=phase==='prove'?await h.post('register',confirm):null;
    const [k,raw]=[...h.db.entries()].find(([k,v])=>k.includes(':stage:')&&v!=='used');
    const row=JSON.parse(raw);
    assert.equal(row.kind,phase);
    assert.ok(!('binding' in row));
    if(b)row.credential.counter=1;
    else row.expires-=1;
    h.db.set(k,JSON.stringify(row));
    const body=b?{handle:b.handle,response:assertion(b.options,a.options.user.id)}:confirm;
    assert.equal(await h.post(phase,body),null);
    assert.equal(h.attempts,0);
  }
});

test('full private ceremony uses a fresh split Preview reader per request and never sends grant fields to identity', async()=>{
  const h=await privateScenario(),e={VERCEL_ENV:'preview',VERCEL_PROJECT_ID:'prj_5IwFEeLP9unCEBYWaKXcFvaGfbgm',
    TL_EP39_PREVIEW_B_STORAGE:'shared-restricted',TL_EP39_PREVIEW_B_REDIS_URL:'https://fixture.upstash.io',
    TL_EP39_PREVIEW_B_REDIS_TOKEN:nonce(),TL_EP39_PREVIEW_B_IDENTITY_TOKEN:nonce(),
    TL_EP39_PREVIEW_B_VAULT_KEY_B64:randomBytes(32).toString('base64')};
  const grant={access:nonce(),refresh:nonce(),until:120000};
  let blob,reads=0,requests=0;
  const attest=async access=>{
    assert.equal(access,grant.access);
    return {permissionScope:'SCOPE_VIEW',accounts:[{accountId:String(h.pins.account),isLive:false}]};
  };
  const {sessionId}=await createReadLeaseVault({key:Buffer.from(e.TL_EP39_PREVIEW_B_VAULT_KEY_B64,'base64'),
    now:h.ports.now,attest,store:{compareAndSet:async(_,old,value)=>{
      assert.equal(old,null);blob=value;return true;
    }}}).admit({accountId:String(h.pins.account),grant});
  const stage=h.ports.stageCommand;
  const fetcher=async(_,{headers,body})=>{
    const cmd=JSON.parse(body);
    if(headers.Authorization==='Bearer '+e.TL_EP39_PREVIEW_B_REDIS_TOKEN){
      assert.deepEqual(cmd,['GET','tl-preview:ep39-b:demo-view-vault:'+sessionId]);
      reads++;
      return Response.json({result:blob});
    }
    assert.ok(headers.Authorization==='Bearer '+e.TL_EP39_PREVIEW_B_IDENTITY_TOKEN);
    assert.ok(cmd[1].startsWith('tl-preview:ep39-b:identity:'));
    for(const v of [sessionId,blob,grant.access,grant.refresh,h.sessionId])assert.ok(!body.includes(v));
    requests++;
    return Response.json({result:await stage(cmd)});
  };
  const bind=()=>Object.assign(h.ports,{leaseId:sessionId},
    previewRegistrationPorts(e,{attest,fetcher,now:h.ports.now}));
  bind();
  const a=await h.post('begin');
  assert.equal(a.options.timeout,50000);
  bind();
  const b=await h.post('register',{handle:a.handle,response:registration(a.options)});
  bind();
  assert.ok(await h.post('prove',{handle:b.handle,response:assertion(b.options,a.options.user.id)}));
  assert.equal(h.attempts,1);
  assert.equal(h.committedUntil,60000);
  assert.equal(reads,10);
  assert.equal(requests,7);
});
