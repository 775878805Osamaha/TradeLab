import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash,generateKeyPairSync,randomBytes,sign} from 'node:crypto';
import {createEp40Authority} from './ep40-authority.mjs';
import {ep40Package,ep40Signer,ep40Version,fixedOrigin as origin} from './ep40-attestation.mjs';
import {createEp40PrivateHost} from './ep40-router.mjs';
import {createReadLeaseVault} from './read-lease.mjs';
import {ep40Device} from './ep40-device.mjs';
import {createEp40Enrollment} from './ep40-enrollment.mjs';
import {identityPrefix} from '../../scripts/private-registration/identity-stages.mjs';

const id=()=>randomBytes(32).toString('base64url');
const hash=data=>createHash('sha256').update(data).digest();
const digest=data=>hash(data).toString('base64url');
const base=origin+'/auth/ctrader/ep40/';

// Minimal in-memory authenticator, no network or device. Production's real
// registration and authentication checks verify this generated P-256 key.
function authenticator(){
  const key=generateKeyPairSync('ec',{namedCurve:'prime256v1'});
  const jwk=key.publicKey.export({format:'jwk'});
  const raw=randomBytes(32),credential=raw.toString('base64url');
  const prefix={type:'public-key',id:credential,rawId:credential,clientExtensionResults:{}};
  const cose=Buffer.concat([Buffer.from('a5010203262001215820','hex'),Buffer.from(jwk.x,'base64url'),
    Buffer.from('225820','hex'),Buffer.from(jwk.y,'base64url')]);
  const auth=flags=>Buffer.concat([hash(new URL(origin).hostname),Buffer.from([flags,0,0,0,0])]);
  const client=(type,challenge,site)=>Buffer.from(JSON.stringify({type,challenge,origin:site,crossOrigin:false}));
  return {
    register(options){
      const data=Buffer.concat([auth(0x45),Buffer.alloc(16),Buffer.from([0,raw.length]),raw,cose]);
      const object=Buffer.concat([Buffer.from('a363666d74646e6f6e656761747453746d74a068617574684461746158','hex'),
        Buffer.from([data.length]),data]);
      return {...prefix,response:{attestationObject:object.toString('base64url'),
        clientDataJSON:client('webauthn.create',options.challenge,origin).toString('base64url')}};
    },
    prove(options,userHandle,{site=origin,challenge=options.challenge,flags=5}={}){
      const body=client('webauthn.get',challenge,site),data=auth(flags);
      return {...prefix,response:{userHandle,clientDataJSON:body.toString('base64url'),
        authenticatorData:data.toString('base64url'),
        signature:sign('sha256',Buffer.concat([data,hash(body)]),key.privateKey).toString('base64url')}};
    }};
}

async function scenario({composed=false}={}){
  let time=Date.now();
  const now=()=>time;
  const pin={installation:id(),authorizationEpoch:id(),owner:'synthetic',account:42,
    permission:'SCOPE_VIEW',demo:true,release:'c'.repeat(40)};
  const state={begun:false,credential:null,writes:0,leaseVersion:id(),inventory:true};
  const sessionId=id(),operator={},verifier=id(),appChallenge=digest(verifier);
  const vaultKey=randomBytes(32),vaultRows=new Map();
  const vaultStore={read:async key=>vaultRows.get(key)??null};
  const demoChannel={mode:'demo',scope:0,reads:0,
    async request(type,{accessToken}){
      assert.equal(type,2149);
      assert.equal(accessToken,'synthetic');
      return {permissionScope:this.scope,ctidTraderAccount:[{ctidTraderAccountId:42,isLive:false}]};
    },
    async ep40DemoTrader(account,access){
      assert.equal(account,42);
      assert.equal(access,'synthetic');
      this.reads++;
      return {balance:87654,moneyDigits:2,depositAssetId:2};
    },
    async symbols(){return [{symbolId:7,symbolName:'DEMO'}];},
    async symbolDetails(){throw Error('unused');},
    async history(){throw Error('unused');},
    async subscribeWithLifecycle(){throw Error('unused');}};
  let lease=id();
  if(composed){
    const real=createReadLeaseVault({key:vaultKey,now,
      store:{...vaultStore,compareAndSet:async(key,_old,row)=>{vaultRows.set(key,row);return true;}},
      attest:async()=>({permissionScope:0,accounts:[{accountId:'42',isLive:false}]})});
    ({sessionId:lease}=await real.admit({accountId:'42',grant:{
      access:'synthetic',refresh:'unused',until:now()+3600000}}));
    state.leaseVersion=(await real.verifiedAccessWindow(lease,'42',new AbortController().signal)).version;
  }
  const macKey=randomBytes(32),records=new Map();
  const expires=now()+110000,issued=now()-1000;
  const release={origin,signer:ep40Signer,versionCode:ep40Version,packageName:ep40Package,
    source:pin.release,approved:true,issued,expires:now()+3600000};
  const owner={owner:pin.owner,sessionId,operator,verified:true,intent:'first_enrollment',
    origin,issued,expires};
  const installation={...pin,...release,browserDigest:digest(sessionId),appChallenge,
    verified:true,expires};
  const inventory={...pin,lease,issued,expires:now()+3600000};
  async function command([op,key,value,flag,condition,ttl]){
    assert.ok(key.startsWith(identityPrefix));
    if(op==='GET')return records.get(key)??null;
    assert.equal(op,'SET');
    if(flag==='NX'){
      if(records.has(key))return null;
      assert.equal(condition,'PX');
      assert.ok(+ttl>0&&+ttl<=86400000);
    }else{
      assert.deepEqual([flag,ttl],['IFEQ','KEEPTTL']);
      if(records.get(key)!==condition)return null;
    }
    records.set(key,value);
    return 'OK';
  }
  // Mirror the existing constrained previewRegistrationPorts command surface.
  async function stageCommand(args){
    const [op,key,value,mode,expiry,ttl]=args;
    assert.ok(key.startsWith(identityPrefix));
    assert.match(key.slice(identityPrefix.length),/^stage:[a-f0-9]{64}:[a-f0-9]{64}$/);
    if(op==='SET'){
      assert.ok(Buffer.byteLength(value)<=5500);
      if(mode==='NX'){
        assert.equal(expiry,'PX');
        assert.ok(+ttl>0&&+ttl<=120000);
        if(value.startsWith('['))state.receiptKey=key;
      }else{
        assert.deepEqual([mode,value,ttl],['IFEQ','used','KEEPTTL']);
      }
    }else assert.equal(op,'GET');
    return command(args);
  }
  const config={enabled:true,authority:pin,lease,sessionId,receiptKeyBytes:randomBytes(32),now,
    stageCommand,verifyRelease:async()=>({...release}),
    authenticateOwner:async metadata=>metadata.headers.get('cookie')==='synthetic=owner'?{...owner}:null,
    verifyInstallation:async who=>who===operator?{...installation}:null,
    verifyInventory:async()=>({state:state.credential?'enrolled':'initial_reserved',
      verified:state.inventory,leaseVersion:state.leaseVersion,passkeyEpoch:state.credential?.epoch,...inventory}),
    claimBegin:async row=>{
      if(state.begun||row.pairDigest!==installation.pairDigest)return false;
      state.begun=true;
      return true;
    },
    market:{async verifiedAccessWindow(saved,account){
      assert.deepEqual([saved,account],[lease,'42']);
      state.beforeRead?.();
      return {version:state.leaseVersion,expires:release.expires};
    }},
    custody:{
      registrationAuthority:async who=>who===operator&&!state.credential?pin:null,
      registrationReservation:async who=>who===operator&&!state.credential?
        {...pin,state:'initial_reserved',browserDigest:digest(sessionId),expires}:null},
    store:{async installInitial({record}){
      if(state.credential)return false;
      state.credential=structuredClone(record);
      state.writes++;
      return true;
    }},
    ownerStore:{async readOwner(){
      const c=state.credential;
      return c?{...c,credential:{...c.credential,publicKey:Buffer.from(c.credential.publicKey,'base64url')}}:null;
    }}};
  // Rebuild the full private adapter on every call. No local approval cache
  // or fixture proof object can bridge the registration and mobile exchange.
  const host={enabled:true,registration:true,owner:config,macKey,identityCommand:command,
    store:vaultStore,vaultKey,demoChannel,now,
    verifier:{expires:now()+300000,verifyDevice:async()=>pin.installation}};
  function cold(){
    if(composed){
      const router=createEp40PrivateHost(host);
      return {device:router,post:router.http};
    }
    const {admission,enrollment}=createEp40Authority(config);
    const device=ep40Device({admission,command,macKey,now,verifyDevice:async()=>pin.installation});
    return {device,post:createEp40Enrollment({...enrollment,device,now})};
  }
  async function mobile(path,data){
    const reply=await cold().device.http(new Request(base+path,{method:'POST',
      headers:{'content-type':'application/json'},body:JSON.stringify(data)}));
    return reply.ok?reply.json():null;
  }
  const pair={operation:'pair',appChallenge};
  const {challenge}=await mobile('challenge',pair);
  const {handle}=await mobile('proof',{...pair,challenge,
    proof:{keyId:pin.installation,chain:[],signature:'synthetic'}});
  installation.initialChallenge=challenge;
  installation.pairDigest=digest(handle);

  async function post(step,body={}){
    const response=await cold().post(new Request(base+'enroll/'+step,{method:'POST',
      headers:{cookie:'synthetic=owner',origin,'sec-fetch-site':'same-origin','content-type':'application/json'},
      body:JSON.stringify({pair:handle,body})}));
    return response.ok?response.json():null;
  }
  async function enroll(options={}){
    const auth=authenticator();
    const a=await post('begin');
    assert.ok(a);
    const b=await post('register',{handle:a.handle,response:auth.register(a.options)});
    assert.ok(b);
    return post('prove',{handle:b.handle,response:auth.prove(b.options,a.options.user.id,options)});
  }
  return {config,pin,release,owner,installation,inventory,state,records,post,cold,enroll,handle,verifier,host,
    exchange:()=>mobile('exchange',{handle,verifier}),advance:ms=>time+=ms};
}

test('private EP40 authority is opt-in and rejects EP39, missing or substituted evidence',async()=>{
  assert.equal(createEp40Authority(),null);
  assert.throws(()=>createEp40Authority({enabled:true}));
  const f=await scenario();
  assert.throws(()=>createEp40Authority({...f.config,authority:{...f.pin,
    release:'b80486f9cf147aefc411a05a4ff90e6ac213d627'}}));
  assert.throws(()=>createEp40Authority({...f.config,verifyInstallation:undefined}));
  for(const [object,field,value] of [[f.release,'approved',false],[f.release,'versionCode',592001],
      [f.release,'source','d'.repeat(40)],[f.release,'signer','invalid'],[f.release,'packageName','wrong'],
      [f.owner,'owner','another'],[f.owner,'sessionId',id()],[f.owner,'origin','https://wrong.invalid'],
      [f.owner,'issued',f.owner.issued+1001],[f.installation,'browserDigest',id()],
      [f.installation,'initialChallenge',id()],
      [f.installation,'pairDigest',id()],[f.installation,'appChallenge',id()],[f.inventory,'lease',id()],
      [f.inventory,'permission','SCOPE_TRADE'],[f.state,'inventory',false]]){
    const prior=object[field];
    object[field]=value;
    assert.equal(await f.post('begin'),null,field);
    object[field]=prior;
  }
  assert.equal(f.state.begun,false);
  assert.deepEqual(await f.exchange(),{status:'pending'});
  assert.equal(f.state.writes,0);
});

test('actual registrar binds origin, challenge and UV before any private approval',async()=>{
  for(const override of [{site:'https://wrong.invalid'},{challenge:id()},{flags:1}]){
    const f=await scenario();
    assert.equal(await f.enroll(override),null);
    assert.equal(f.state.writes,0);
    assert.deepEqual(await f.exchange(),{status:'pending'});
    assert.equal(await f.post('begin'),null);
  }
});

test('cold EP40 exchange pins the verified lease and credential, with no reusable browser grant',async()=>{
  const f=await scenario();
  assert.deepEqual(await f.exchange(),{status:'pending'});
  assert.equal(await f.enroll(),true);
  assert.equal(f.state.writes,1);
  const key=f.state.receiptKey;
  const receipt=f.records.get(key);
  assert.ok(receipt);
  for(const field of [f.handle,f.verifier,f.config.lease,f.config.sessionId,f.pin.owner,
    f.pin.installation,f.state.credential.credential.id])assert.ok(!receipt.includes(field));
  f.records.set(key,receipt.replace(/"[^"]+"/,JSON.stringify(id())));
  assert.equal(await f.exchange(),null);
  f.records.set(key,receipt);
  const grant=await f.exchange();
  assert.equal(grant.accountId,42);
  assert.equal(await f.exchange(),null);
  const verify=()=>f.cold().device.authorize(grant.sessionToken);
  assert.equal((await verify()).scope,'SCOPE_VIEW');
  const record=f.state.credential;
  for(const [obj,k,bad] of [[record,'epoch',id()],[record.credential,'id',id()],
      [f.state,'leaseVersion',id()],[f.state,'inventory',false],[f.release,'approved',false]]){
    const prior=obj[k];
    obj[k]=bad;
    await assert.rejects(verify());
    obj[k]=prior;
  }
  assert.equal((await verify()).account,42);
  f.state.beforeRead=()=>{f.state.inventory=false;};
  await assert.rejects(verify());
  f.state.inventory=true;
  f.state.beforeRead=()=>{record.enabled=false;};
  await assert.rejects(verify());
  assert.equal(await f.post('begin'),null);
});

test('approval expires independently of a still-live pair, and rejects clock regression',async()=>{
  const f=await scenario();
  assert.equal(await f.enroll(),true);
  f.advance(-1000);
  assert.equal(await f.exchange(),null);
  f.advance(111001);
  assert.equal(await f.exchange(),null);
  assert.equal(f.state.writes,1);
});

test('ambiguous credential commit and absent approval never re-arm or grant access',async()=>{
  for(const loss of ['install','receipt']){
    const f=await scenario();
    const initial=f.config.store.installInitial,command=f.config.stageCommand;
    if(loss==='install'){
      f.config.store.installInitial=async value=>{
        await initial(value);
        throw Error('synthetic_lost_ack');
      };
    }else{
      f.config.stageCommand=async args=>{
        if(args[0]==='SET'&&args[2].startsWith('['))return null;
        return command(args);
      };
    }
    assert.equal(await f.enroll(),null);
    assert.equal(f.state.writes,1);
    assert.deepEqual(await f.exchange(),{status:'pending'});
    assert.equal(await f.post('begin'),null);
    f.advance(120001);
    assert.equal(await f.exchange(),null);
    assert.equal(f.state.writes,1);
    assert.ok(![...f.records.keys()].some(k=>k.includes(':family:')));
  }
});

test('unmounted private host defaults off, isolates key roles and gates first enrollment separately',async()=>{
  const off=createEp40PrivateHost();
  assert.equal((await off.http(new Request(base+'challenge'))).status,404);
  assert.throws(()=>createEp40PrivateHost({enabled:true}));
  const f=await scenario({composed:true});
  const {host}=f;
  for(const change of [{macKey:host.vaultKey},{vaultKey:host.owner.receiptKeyBytes},
      {macKey:host.owner.receiptKeyBytes},{registration:'true'},
      {demoChannel:{...host.demoChannel,mode:'live'}},
      {verifier:{...host.verifier,expires:host.now()}}]){
    assert.throws(()=>createEp40PrivateHost({...host,...change}));
  }
  host.registration=false;
  assert.equal(await f.post('begin'),null);
  assert.equal(f.state.begun,false);
  assert.equal(f.state.writes,0);
});

test('cold composition binds real passkey checks to one sealed demo lease and current inventory',async()=>{
  const f=await scenario({composed:true});
  f.config.market={verifiedAccessWindow:async()=>{throw Error('wrong authority port');}};
  assert.deepEqual(await f.exchange(),{status:'pending'});
  assert.equal(await f.enroll(),true);
  assert.equal(f.state.writes,1);
  const grant=await f.exchange();
  assert.equal(grant.accountId,42);
  f.host.registration=false;
  const read=(name,host=createEp40PrivateHost(f.host))=>host.http(
    new Request(origin+'/v1/owner-read/'+name,{headers:{authorization:'Bearer '+grant.sessionToken}}));
  const data=await read('balance');
  assert.equal(data.status,200);
  assert.equal((await data.json()).balance,'876.54');
  assert.deepEqual(await (await read('symbols')).json(),{symbols:[{id:7,name:'DEMO'}]});
  const channel=f.host.demoChannel;
  channel.scope=1;
  assert.notEqual((await read('balance')).status,200);
  channel.scope=0;
  f.state.inventory=false;
  assert.notEqual((await read('balance')).status,200);
  f.state.inventory=true;
  const active=createEp40PrivateHost(f.host);
  f.advance(300001);
  assert.notEqual((await read('balance',active)).status,200);
  assert.equal(channel.reads,1);
});

test('owner cannot attach a different sealed lease generation during registration',async()=>{
  const f=await scenario({composed:true});
  f.state.leaseVersion=id();
  assert.equal(await f.post('begin'),null);
  assert.equal(f.state.begun,false);
  assert.equal(f.state.writes,0);
});
