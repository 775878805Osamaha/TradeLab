import test from 'node:test';
import assert from 'node:assert/strict';
import {randomBytes,createHash,sign} from 'node:crypto';
import {execFileSync} from 'node:child_process';
import {mkdtempSync,readFileSync,writeFileSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {AsnSerializer,OctetString} from '@peculiar/asn1-schema';
import {KeyDescription,RootOfTrust,AttestationPackageInfo,AttestationApplicationId,IntegerSet,
  AuthorizationList,id_ce_keyDescription} from '@peculiar/asn1-android';
import {androidProof,checkAndroidExtension,ep40Signer,fixedOrigin} from './ep40-attestation.mjs';
import {createEp40Enrollment} from './ep40-enrollment.mjs';
import {ep40Device} from './ep40-device.mjs';
import {identityPrefix} from '../../scripts/private-registration/identity-stages.mjs';
const id=()=>randomBytes(32).toString('base64url');
const hash=x=>createHash('sha256').update(x).digest('base64url');
const oct=x=>new OctetString(Buffer.from(x));
const der=x=>Buffer.from(AsnSerializer.serialize(x));
function statement(nonce,{level=1,locked=true,pkg='com.tradelab.integratedpreview.ctrader',
    signer=ep40Signer,version=592002,boot=0}={}){
  const app=new AttestationApplicationId({
    packageInfos:[new AttestationPackageInfo({packageName:oct(pkg),version})],
    signatureDigests:[oct(Buffer.from(signer,'hex'))]});
  return der(new KeyDescription({
    attestationVersion:3,keymasterVersion:4,attestationSecurityLevel:level,keymasterSecurityLevel:level,
    attestationChallenge:oct(Buffer.from(nonce,'base64url')),uniqueId:oct(''),
    softwareEnforced:new AuthorizationList({attestationApplicationId:oct(der(app))}),
    teeEnforced:new AuthorizationList({origin:0,algorithm:3,ecCurve:1,keySize:256,
      purpose:new IntegerSet([2]),digest:new IntegerSet([4]),
      rootOfTrust:new RootOfTrust({deviceLocked:locked,verifiedBootState:boot,
        verifiedBootKey:oct(randomBytes(32)),verifiedBootHash:oct(randomBytes(32))})})}));
}

test('Android DER policy pins nonce, package, signer, update code and verified locked hardware',()=>{
  const n=id();
  assert.ok(checkAndroidExtension(statement(n),n));
  for(const bad of [{level:0},{locked:false},{pkg:'other'},{version:592001},
      {signer:'ff'.repeat(32)},{boot:2}])assert.throws(()=>checkAndroidExtension(statement(n,bad),n));
  assert.throws(()=>checkAndroidExtension(statement(id()),n));
});

test('synthetic X.509 fixture, P-256 possession and revocation gate. No hardware evidence',async t=>{
  const dir=mkdtempSync(join(tmpdir(),'ep40-cert-'));
  t.after(()=>rmSync(dir,{recursive:true,force:true}));
  const openssl=(...args)=>execFileSync('openssl',args,{cwd:dir,stdio:['ignore','pipe','ignore']});
  const challenge=id(),appChallenge=id();
  for(const name of ['root','leaf']){
    openssl('ecparam','-name','prime256v1','-genkey','-noout','-out',name+'.key');
    openssl('req','-new','-key',name+'.key','-subj','/CN=Fixture'+name,'-out',name+'.csr');
  }
  writeFileSync(join(dir,'root.ext'),'basicConstraints=critical,CA:TRUE\nkeyUsage=critical,keyCertSign,cRLSign\n');
  openssl('x509','-req','-in','root.csr','-signkey','root.key','-days','1','-extfile','root.ext','-out','root.pem');
  writeFileSync(join(dir,'leaf.ext'),'basicConstraints=critical,CA:FALSE\n'+id_ce_keyDescription+
    '=DER:'+statement(challenge).toString('hex')+'\n');
  openssl('x509','-req','-in','leaf.csr','-CA','root.pem','-CAkey','root.key','-set_serial','2',
    '-days','1','-extfile','leaf.ext','-out','leaf.pem');
  const chain=['leaf','root'].map(n=>openssl('x509','-in',n+'.pem','-outform','DER').toString('base64url'));
  const keyId=hash(openssl('pkey','-in','leaf.key','-pubout','-outform','DER'));
  const signature=sign('sha256',Buffer.from(['tradelab.ep40.device.v1',fixedOrigin,'pair',challenge,
    appChallenge].join('\n')),readFileSync(join(dir,'leaf.key'))).toString('base64url');
  const input={challenge,appChallenge,initialChallenge:challenge,operation:'pair',proof:{chain,keyId,signature}};
  const check=(revoked=false)=>androidProof({trustedRoots:[Buffer.from(chain[1],'base64url')],
    validatePath:async certs=>({trusted:true,revocationChecked:certs.length,revoked,validUntil:Date.now()+1000})});
  assert.equal(await check()(input),keyId);
  await assert.rejects(check(true)(input));
  await assert.rejects(check()({...input,operation:'disconnect'}));
  await assert.rejects(check()({...input,appChallenge:id()}));
  await assert.rejects(check()({...input,proof:{...input.proof,chain:chain.concat(chain)}}));
  // A new signature proves possession. It cannot change the one-time
  // attestation challenge embedded in this installation's certificate.
  const fresh=id();
  const signed=operation=>({...input,operation,challenge:fresh,proof:{...input.proof,
    signature:sign('sha256',Buffer.from(['tradelab.ep40.device.v1',fixedOrigin,operation,
      fresh,appChallenge].join('\n')),readFileSync(join(dir,'leaf.key'))).toString('base64url')}});
  assert.equal(await check()(signed('resume')),keyId);
  assert.equal(await check()(signed('disconnect')),keyId);
  await assert.rejects(check()({...signed('pair'),initialChallenge:fresh}));
  await assert.rejects(check()(signed('pair')));
});

function fixture(){
  const records=new Map(), keyId=id(),verifier=id(),appChallenge=hash(verifier);
  let time=Date.now(), fault=false, pause;
  const now=()=>time;
  const pin={owner:'synthetic',account:42,installation:keyId,lease:id(),authorizationEpoch:id(),
    release:'b'.repeat(40),demo:true,permission:'SCOPE_VIEW',passkeyActive:true,passkeyUV:true,
    ownerVerified:true,demoVerified:true,inventoryVerified:true,expires:time+3600000};
  const service=ep40Device({now,macKey:randomBytes(32),
    async command([op,k,value,flag,expected,ttl]){
      assert.ok(k.startsWith(identityPrefix+'ep40:'));
      if(op==='GET')return records.get(k)??null;
      assert.equal(op,'SET');
      if(flag==='NX'){
        assert.equal(expected,'PX');assert.ok(+ttl>0);
        if(records.has(k))return null;
      }else{
        assert.equal(flag,'IFEQ');assert.equal(ttl,'KEEPTTL');
        if(records.get(k)!==expected)return null;
      }
      records.set(k,value);
      if(fault&&k.includes(':family:'))throw Error('synthetic_lost_ack');
      return 'OK';
    },
    // This fixture tests the state machine, independent of the DER tests.
    async verifyDevice({proof}){return proof.keyId===keyId?keyId:null},
    admission:{async current(){await pause?.();return {...pin}},async approved(row){
      return pin.pending?null:{...row,...pin};
    }}});
  async function post(path,fields){
    const res=await service.http(new Request(fixedOrigin+'/auth/ctrader/ep40/'+path,{
      method:'POST',headers:{'content-type':'application/json'},body:JSON.stringify(fields)}));
    assert.equal(res.headers.get('cache-control'),'no-store');
    return res.ok?res.json():null;
  }
  async function prepare(operation,reference){
    const input={operation,appChallenge,...reference?{reference}:{}};
    const {challenge}=await post('challenge',input);
    return {...input,challenge,proof:{keyId,chain:[],signature:''}};
  }
  const prove=async(...args)=>post('proof',await prepare(...args));
  const begin=async()=>({handle:(await prove('pair')).handle,verifier});
  return {post,prepare,prove,begin,pin,records,service,now,setPause:value=>pause=value,advance:x=>time+=x,fail:v=>fault=v};
}
test('pair, single exchange, cold resume, stale ticket invalidation and retryable disconnect',async()=>{
  const f=fixture(),data=await f.begin();
  f.pin.pending=true;
  assert.deepEqual(await f.post('exchange',data),{status:'pending'});
  f.pin.pending=false;
  assert.equal(await f.post('exchange',{...data,verifier:id()}),null);
  const grants=await Promise.all(Array.from({length:12},()=>f.post('exchange',data)));
  assert.equal(grants.filter(Boolean).length,1);
  const a=grants.find(Boolean);
  assert.equal((await f.service.authorize(a.sessionToken)).account,42);
  const binding={installation:f.pin.installation,digest:hash(a.sessionToken)};
  assert.equal((await f.service.authorizeTicket(binding)).scope,'SCOPE_VIEW');
  const race=await Promise.all([f.prove('resume',a.reference),f.prove('resume',a.reference)]);
  assert.equal(race.filter(Boolean).length,1);
  const b=race.find(Boolean);
  assert.notEqual(b.reference,a.reference);
  await assert.rejects(f.service.authorize(a.sessionToken));
  await assert.rejects(f.service.authorizeTicket(binding));
  assert.equal(await f.prove('resume',a.reference),null);
  for(const raw of f.records.values())for(const field of [data.verifier,data.handle,b.reference,b.sessionToken])
    assert.ok(!raw.includes(field));
  f.fail(true);
  assert.equal(await f.prove('disconnect',b.reference),null);
  f.fail(false);
  assert.deepEqual(await f.prove('disconnect',b.reference),{disconnected:true});
  await assert.rejects(f.service.authorize(b.sessionToken));
  assert.equal(await f.prove('resume',b.reference),null);
});
test('even a synthetic second approval cannot overwrite a revoked installation family',async()=>{
  const f=fixture(),grant=await f.post('exchange',await f.begin());
  assert.deepEqual(await f.prove('disconnect',grant.reference),{disconnected:true});
  const family=[...f.records.keys()].find(key=>key.includes(':family:'));
  const revoked=f.records.get(family);
  assert.equal(await f.post('exchange',await f.begin()),null);
  assert.equal(f.records.get(family),revoked);
  await assert.rejects(f.service.authorize(grant.sessionToken));
  assert.equal(await f.prove('resume',grant.reference),null);
  assert.deepEqual(await f.prove('disconnect',grant.reference),{disconnected:true});
});
test('expiry, nonce replay, operation swapping, altered storage and URL injection fail closed',async()=>{
  const f=fixture(),q=await f.prepare('pair');
  assert.equal(await f.post('proof',{...q,operation:'resume'}),null);
  assert.equal(await f.post('proof',{...q,url:'https://invalid.invalid'}),null);
  assert.ok(await f.post('proof',q));
  assert.equal(await f.post('proof',q),null);
  const late=await f.prepare('pair');
  f.advance(120001);
  assert.equal(await f.post('proof',late),null);
  const corrupt=await f.prepare('pair');
  const last=[...f.records.keys()].at(-1);
  f.records.set(last,f.records.get(last).replace('pair','resume'));
  assert.equal(await f.post('proof',corrupt),null);
});
test('access cannot outlive owner, Demo VIEW, passkey, policy epoch or the mobile deadline',async()=>{
  for(const change of [{demo:false},{permission:'SCOPE_TRADE'},{passkeyUV:false},{ownerVerified:false},
    {demoVerified:false},{inventoryVerified:false},{installation:id()},{passkeyActive:false}]){
    const f=fixture(),q=await f.begin();
    Object.assign(f.pin,change);
    assert.equal(await f.post('exchange',q),null);
  }
  const f=fixture(),a=await f.post('exchange',await f.begin());
  f.pin.authorizationEpoch=id();
  await assert.rejects(f.service.authorize(a.sessionToken));
  const g=fixture(),b=await g.post('exchange',await g.begin());
  g.advance(600000);
  await assert.rejects(g.service.authorize(b.sessionToken));
});

test('a disconnect while owner inventory is checked denies the already running read',async()=>{
  const f=fixture(),session=await f.post('exchange',await f.begin());
  const reached=Promise.withResolvers(),release=Promise.withResolvers();
  f.setPause(async()=>{reached.resolve();await release.promise;});
  const pending=f.service.authorize(session.sessionToken);
  await reached.promise;
  assert.deepEqual(await f.prove('disconnect',session.reference),{disconnected:true});
  release.resolve();
  await assert.rejects(pending,/device_unavailable/);
});

test('EP40 bridge begins the real registrar once for an authenticated, independently bound pair',async()=>{
  const f=fixture(),{handle,verifier}=await f.begin();
  const operator={},sessionId=id(),expires=f.now()+90000,leaseVersion=id();
  const stages=new Map();
  let accepted=false;
  const ports={sessionId,authority:f.pin,
    async authenticate(){
      return {...f.pin,operator,sessionId,intent:'first_enrollment',installationVerified:true,
        expires,pairDigest:hash(handle),appChallenge:hash(verifier),leaseVersion};
    },
    custody:{
      async registrationAuthority(who){return who===operator?f.pin:null;},
      async registrationReservation(who){
        return who===operator?{...f.pin,state:'initial_reserved',browserDigest:hash(sessionId),expires}:null;
      }},
    async acceptBegin(){if(accepted)return false;accepted=true;return true;},
    async stageCommand([op,key,value,mode,px,ttl]){
      assert.ok(key.startsWith(identityPrefix+'stage:'));
      assert.deepEqual([op,mode,px],['SET','NX','PX']);
      assert.ok(Number(ttl)<=90000);
      stages.set(key,value);
      return 'OK';
    },
    store:{async installInitial(){throw Error('no_install_during_begin');}}};
  const http=createEp40Enrollment({enabled:true,device:f.service,now:f.now,resolveOwner:async()=>ports});
  const begin=pair=>http(new Request(fixedOrigin+'/auth/ctrader/ep40/enroll/begin',{method:'POST',
    headers:{origin:fixedOrigin,'sec-fetch-site':'same-origin','content-type':'application/json',cookie:'fixture=1'},
    body:JSON.stringify({pair,body:{}})}));
  assert.equal((await begin(id())).status,404);
  assert.equal(accepted,false);
  const result=await begin(handle);
  assert.equal(result.status,200);
  const {options}=await result.json();
  assert.equal(options.rp.id,new URL(fixedOrigin).hostname);
  assert.equal(options.authenticatorSelection.userVerification,'required');
  assert.equal((await begin(handle)).status,404);
  assert.equal(stages.size,1);
  for(const raw of stages.values())for(const value of [handle,verifier,sessionId,leaseVersion])
    assert.ok(!raw.includes(value));
});
