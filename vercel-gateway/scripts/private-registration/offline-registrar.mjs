// Test process only. All state lives in a disposable local Redis socket.
// No listener, broker, deploy configuration or owner-supplied identifiers.
import {offlineResume} from './offline-resume.mjs';
import {protectedRegistration} from './protected-registration.mjs';
import {execFile} from 'node:child_process';
import {promisify} from 'node:util';
import {randomBytes} from 'node:crypto';
import {createInterface} from 'node:readline';
import assert from 'node:assert/strict';
import {createPrivatePasskeyCustody} from '../owner-passkey-custody.mjs';
import {createPrivatePasskeyRegistrar} from '../owner-passkey-enroll.mjs';
import {createPrivatePasskeyEnrollmentStore} from '../owner-passkey-enroll-store.mjs';
import {createRedisOwnerPasskeyStore} from '../../preview-ctrader-host/read-data/owner-passkey-redis.mjs';
import {createOwnerPasskeyProof,ownerPasskeyOrigin} from '../../preview-ctrader-host/read-data/owner-passkey-proof.mjs';

const [cli,port,mode]=process.argv.slice(2);
const loss=mode==='loss';
const command=async args=>{
  const {stdout}=await promisify(execFile)(cli,['-h','127.0.0.1','-p',port,'--json',...args.map(String)],
    {timeout:2000,env:{REDISCLI_AUTH:process.env.REDISCLI_AUTH}});
  return JSON.parse(stdout);
};
const nonce=()=>randomBytes(32).toString('base64url');
const sessionId=nonce(),appChallenge=nonce();
const op={}, pins={origin:ownerPasskeyOrigin,owner:'offline-'+mode,account:42,
  demo:true,permission:'SCOPE_VIEW',release:'a'.repeat(40),installation:nonce()};
const custody=createPrivatePasskeyCustody({pins,command,sessionId,
  verifyOwnerInventory:async (candidate,target)=>candidate===op?{...target,
    state:'verified_no_prior_enrollment',issued:Date.now()-1000,expires:Date.now()+100000}:null,
  authorizeCustodian:async candidate=>candidate===op,verifyRelease:async config=>config.release===pins.release});
const registrar=createPrivatePasskeyRegistrar({
  store:createPrivatePasskeyEnrollmentStore({...pins,sessionId,command}),
  authorizeOperator:candidate=>custody.registrationAuthority(candidate)});
const request=expectedRevision=>({expectedRevision,operationId:nonce()});
assert.ok(await custody.arm(op,request(0)));
assert.equal(await registrar.begin({}),null);
const authority=await custody.registrationAuthority(op);
const reservation=await custody.registrationReservation(op);
assert.equal(reservation?.state,'initial_reserved');
const session={sessionId,appChallenge,...authority,operator:op,expires:reservation.expires,
  ownerVerified:true,installationVerified:true,demoVerified:true};
const writeStore=createPrivatePasskeyEnrollmentStore({...pins,sessionId,command});
const handler=protectedRegistration({authority,sessionId,appChallenge,custody,
  store:{...writeStore,async installInitial(...args){
    const applied=await writeStore.installInitial(...args);
    if(loss&&applied)throw Error('simulated_ack_loss');
    return applied;
  }},authenticate:async()=>({...session})});
function send(step,body={},extra={}){
  return handler(new Request(ownerPasskeyOrigin+'/auth/ctrader/preview34/private-registration/'+step,
    {method:'POST',headers:{origin:ownerPasskeyOrigin,'sec-fetch-site':'same-origin',
      'content-type':'application/json',...extra},body:JSON.stringify(body)}));
}
for(const [key,value] of Object.entries({ownerVerified:false,installationVerified:false,
  demoVerified:false,appChallenge:nonce(),sessionId:nonce(),account:43,installation:nonce(),authorizationEpoch:nonce(),operator:{},
  permission:'SCOPE_TRADE',expires:Date.now()-1})){
  const saved=session[key];
  session[key]=value;
  assert.equal((await send('begin')).status,403);
  session[key]=saved;
}
for(const response of [await send('begin',{account:42}),await send('begin?ignored'),
  await send('begin',{},{origin:'https://wrong.invalid'}),await send('begin',{}, {'sec-fetch-site':'cross-site'}),
  await send('begin',{field:'x'.repeat(17000)})])assert.equal(response.status,403);
const store=createRedisOwnerPasskeyStore({...pins,origin:'https://fixture.upstash.io',
  token:'synthetic-redis-test-token',
  fetcher:async(_,{body})=>Response.json({result:await command(JSON.parse(body))})});
const runtime=createOwnerPasskeyProof({store});
const challenge=nonce();
let verification,inquiry,resume;
for await(const line of createInterface({input:process.stdin})){
  const {step,body}=JSON.parse(line);
  let result;
  if(['begin','register','prove'].includes(step)){
    const response=await send(step,body??{});
    assert.equal(response.status,loss&&step==='prove'?403:200);
    assert.equal(response.headers.get('cache-control'),'no-store');
    result=response.ok?await response.json():false;
  }
  if(step==='prove'){
    assert.equal(result,!loss);
    inquiry={authorizationEpoch:authority.authorizationEpoch,handle:body.handle};
    const check=async delta=>custody.reconcileInitial(op,{...inquiry,...delta});
    assert.equal(await custody.reconcileInitial({},inquiry),'unconfirmed');
    assert.equal(await check({handle:nonce()}),'unconfirmed');
    assert.equal(await check({authorizationEpoch:nonce()}),'unconfirmed');
    assert.equal(await check({}),'confirmed_initial_commit');
    assert.equal(await check({}),'confirmed_initial_commit');
    assert.equal((await send('prove',body)).status,403);
    assert.notEqual(await registrar.prove(op,body),true);
    assert.equal(await registrar.begin(op),null);
  }else if(step==='resume-init'&&!loss&&!resume){
    resume=await offlineResume({proof:runtime,store,command,pins});
    result=resume.init;
  }else if(step==='resume-http'){
    result=await resume.http(body);
  }else if(step==='resume-accept'){
    result=await resume.accept(body);
  }else if(step==='options'){
    verification=await runtime.begin(challenge);
    result=verification.options;
  }else if(step==='verify'){
    const verified=await runtime.finish(verification.browser,body);
    assert.equal(verified?.appChallenge,challenge);
    assert.equal(verified?.account,pins.account);
    assert.equal(await runtime.finish(verification.browser,body),null);
    // A fresh assertion has advanced the revision. Never confirm a stale receipt.
    assert.equal(await custody.reconcileInitial(op,inquiry),'unconfirmed');
    assert.equal(await custody.retire({},request(1)),null);
    assert.equal((await custody.retire(op,request(1))).phase,'retired');
    assert.equal(await custody.arm(op,request(2)),null);
    assert.equal(await custody.reconcileInitial(op,inquiry),'unconfirmed');
    assert.equal(await runtime.consumeProof(verified),null);
    assert.equal(await runtime.begin(nonce()),null);
    result=true;
  }else if(!['begin','register'].includes(step))throw Error('unexpected fixture step');
  console.log(JSON.stringify(result));
}
