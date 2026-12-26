// Private EP40 composition only. No default ports, environment lookup,
// listener, deployment hook, custody arming or broker authorization.
import {createHash,createHmac,timingSafeEqual} from 'node:crypto';
import {ep40Package,ep40Signer,ep40Version,fixedOrigin} from './ep40-attestation.mjs';
import {privatePasskeyAuthority} from '../../scripts/owner-passkey-enroll.mjs';
import {sessionDigest} from '../../scripts/owner-passkey-enroll-store.mjs';
import {identityPrefix} from '../../scripts/private-registration/identity-stages.mjs';

const ceremony=120000,day=86400000;
const fail=()=>{throw Error('ep40_authority_unavailable');};
const check=ok=>{if(!ok)fail();};
const positive=n=>Number.isSafeInteger(n)&&n>0;
const canonical=(s,max)=>typeof s==='string'&&s.length>0&&s.length<=max&&
  /^[\w-]+$/.test(s)&&Buffer.from(s,'base64url').toString('base64url')===s;
const opaque=s=>canonical(s,43)&&s.length===43;
const matches=(pin,row)=>Object.entries(pin).every(([k,v])=>v===row?.[k]);
const equal=(a,b)=>opaque(a)&&opaque(b)&&timingSafeEqual(Buffer.from(a),Buffer.from(b));
const hex=value=>createHash('sha256').update(JSON.stringify(value)).digest('hex');
const previousRelease='b80486f9cf147aefc411a05a4ff90e6ac213d627';
const build=Object.freeze({origin:fixedOrigin,packageName:ep40Package,
  versionCode:ep40Version,signer:ep40Signer});

// The private host supplies independent release, installation, owner and
// inventory verifiers. No session, installation or account comes from a
// request body. claimBegin must atomically consume the operator's one-time
// authorization for this exact ceremony across cold hosts.
export function createEp40Authority({enabled=false,authority,lease,sessionId,receiptKeyBytes,
  verifyRelease,authenticateOwner,verifyInstallation,verifyInventory,claimBegin,
  market,custody,store,ownerStore,stageCommand,now=Date.now}={}){
  if(enabled===false)return null;
  const pin=privatePasskeyAuthority(authority);
  const browserDigest=sessionDigest(sessionId);
  check(enabled===true&&pin&&pin.release!==previousRelease&&browserDigest&&opaque(lease)&&
    Buffer.isBuffer(receiptKeyBytes)&&receiptKeyBytes.length===32&&
    [verifyRelease,authenticateOwner,verifyInstallation,verifyInventory,claimBegin,
      market?.verifiedAccessWindow,custody?.registrationReservation,custody?.registrationAuthority,
      store?.installInitial,ownerStore?.readOwner,stageCommand,now].every(f=>typeof f==='function'));
  Object.freeze(pin);
  const key=Buffer.from(receiptKeyBytes);
  // Keep the existing restricted identity-stage command grammar. A separate
  // hash domain prevents confusion with registration and proof stages.
  const lane=hex(['ep40.approval.v1',pin.installation,pin.authorizationEpoch,browserDigest]);
  const receiptKey=digest=>identityPrefix+'stage:'+lane+':'+hex(['pair',digest]);
  const expected=Object.freeze({...build,source:pin.release});
  const mac=(...fields)=>createHmac('sha256',key)
    .update(JSON.stringify(['ep40.private.admission.v1',pin,lease,...fields])).digest('base64url');
  let last=0;
  function stamp(signal){
    signal?.throwIfAborted();
    const time=now();
    check(positive(time)&&time>=last);
    last=time;
    return time;
  }
  function fresh(row,limit,signal){
    const time=stamp(signal);
    check(positive(row?.issued)&&row.issued<=time&&positive(row.expires)&&
      row.expires>time&&row.expires-row.issued<=limit);
    return row.expires;
  }
  async function inventoryAt(state,signal){
    const inventory=await verifyInventory(pin,signal);
    check(matches(pin,inventory)&&inventory.state===state&&inventory.verified===true&&
      inventory.lease===lease&&opaque(inventory.leaseVersion));
    return {expires:fresh(inventory,day,signal),
      leaseVersion:inventory.leaseVersion,passkeyEpoch:inventory.passkeyEpoch};
  }
  async function qualify(state,signal){
    stamp(signal);
    const release=await verifyRelease(expected,signal);
    check(matches(expected,release)&&release.approved===true);
    const end=fresh(release,day,signal);
    const {expires:until,leaseVersion,passkeyEpoch}=await inventoryAt(state,signal);
    // The existing vault verifies Demo, view-only scope, one account and
    // unchanged ciphertext. Only an access window is requested here.
    const window=await market.verifiedAccessWindow(lease,String(pin.account),signal);
    check(window?.version===leaseVersion&&positive(window.expires));
    // Revocation may race a slow read of the broker's access window.
    const latest=await inventoryAt(state,signal);
    check(latest.leaseVersion===leaseVersion&&latest.passkeyEpoch===passkeyEpoch);
    const expires=Math.min(end,until,window.expires,latest.expires);
    check(stamp(signal)<expires);
    return {expires,leaseVersion,passkeyEpoch};
  }

  // A session stays tied to the original credential and lease even after its
  // short-lived approval disappears. Counter increments alone are permitted.
  function binding(record,leaseVersion){
    const c=record?.credential;
    const encoded=c?.publicKey instanceof Uint8Array
      ?Buffer.from(c.publicKey).toString('base64url'):c?.publicKey;
    check(record?.enabled===true&&record.demo===true&&record.permission==='SCOPE_VIEW'&&
      record.owner===pin.owner&&record.account===pin.account&&positive(record.revision)&&
      opaque(record.epoch)&&typeof record.initialReceipt==='string'&&
      /^[0-9a-f]{64}$/.test(record.initialReceipt)&&canonical(c?.id,1024)&&
      opaque(c.userHandle)&&canonical(encoded,2731)&&Buffer.from(encoded,'base64url').length>=16&&
      Number.isSafeInteger(c.counter)&&c.counter>=0&&c.counter<=0xffffffff);
    return mac('active',leaseVersion,record.epoch,record.initialReceipt,c.id,c.userHandle,encoded);
  }
  async function active(signal){
    const {expires,leaseVersion,passkeyEpoch}=await qualify('enrolled',signal);
    const record=await ownerStore.readOwner(signal);
    check(opaque(passkeyEpoch)&&record?.epoch===passkeyEpoch&&stamp(signal)<expires);
    const admissionBinding=binding(record,leaseVersion);
    return {...pin,lease,expires,admissionBinding,
      inventoryVerified:true,passkeyActive:true,demoVerified:true};
  }
  const proof=(pair,bound,issued,expires)=>mac('approved',browserDigest,pair.pairDigest,
    pair.appChallenge,pair.initialChallenge,bound,issued,expires);

  async function approved(pair,signal){
    const time=stamp(signal);
    check(pair?.keyId===pin.installation&&opaque(pair.pairDigest)&&opaque(pair.appChallenge)&&
      opaque(pair.initialChallenge)&&positive(pair.expires)&&pair.expires>time&&pair.expires-time<=ceremony);
    const raw=await stageCommand(['GET',receiptKey(pair.pairDigest)],signal);
    stamp(signal);
    if(raw===null)return null; // Waiting for independent, verified enrollment.
    check(typeof raw==='string'&&raw.length<=160);
    const row=JSON.parse(raw);
    check(Array.isArray(row)&&row.length===3);
    const [issued,expires,tag]=row;
    fresh({issued,expires},ceremony,signal);
    const grant=await active(signal);
    check(stamp(signal)<Math.min(pair.expires,expires)&&
      equal(tag,proof(pair,grant.admissionBinding,issued,expires)));
    return {...grant,passkeyUV:true,ownerVerified:true,
      pairDigest:pair.pairDigest,appChallenge:pair.appChallenge};
  }

  async function current(saved,signal){
    check(matches(pin,saved)&&saved.lease===lease&&opaque(saved.admissionBinding));
    const grant=await active(signal);
    check(equal(saved.admissionBinding,grant.admissionBinding));
    return grant;
  }

  async function resolveOwner(metadata,signal){
    stamp(signal);
    const route=fixedOrigin+'/auth/ctrader/ep40/enroll';
    check(metadata instanceof Request&&metadata.body===null&&metadata.headers.get('cookie')&&
      [...metadata.headers.keys()].every(k=>k==='cookie')&&
      (metadata.method==='GET'&&metadata.url===route||
       metadata.method==='POST'&&['begin','register','prove'].some(s=>metadata.url===route+'/'+s)));
    let first,deadline=Infinity;
    async function authenticate(_request,sig){
      stamp(signal);
      const owner=await authenticateOwner(metadata,sig);
      check(owner?.operator&&owner.origin===fixedOrigin&&owner.verified===true&&
        owner.intent==='first_enrollment'&&owner.sessionId===sessionId&&owner.owner===pin.owner);
      const ownerEnd=fresh(owner,ceremony,sig);
      const device=await verifyInstallation(owner.operator,sig);
      check(matches(pin,device)&&matches(expected,device)&&device.verified===true&&
        device.browserDigest===browserDigest&&opaque(device.pairDigest)&&
        opaque(device.appChallenge)&&opaque(device.initialChallenge)&&
        device.appChallenge!==device.initialChallenge);
      const deviceEnd=fresh(device,ceremony,sig);
      const {pairDigest,appChallenge,initialChallenge}=device;
      const scope=await qualify('initial_reserved',sig);
      const {leaseVersion}=scope;
      // Bind the existing registrar's stages to this exact pairing as well
      // as the original lease generation. A new request cannot extend them.
      const bound=mac('ceremony',pairDigest,appChallenge,initialChallenge,leaseVersion);
      first??=Object.freeze({pairDigest,appChallenge,initialChallenge,leaseVersion,bound});
      check(equal(first.bound,bound));
      deadline=Math.min(deadline,ownerEnd,deviceEnd,scope.expires);
      check(stamp(sig)<deadline&&stamp(signal)<deadline);
      return {...pin,operator:owner.operator,sessionId,intent:owner.intent,pairDigest,
        appChallenge,initialChallenge,leaseVersion:bound,ownerVerified:true,inventoryVerified:true,
        demoVerified:true,installationVerified:true,expires:deadline};
    }
    async function acceptBegin(sig){
      check(first&&stamp(sig)<deadline);
      const accepted=await claimBegin(Object.freeze({...pin,browserDigest,...first,expires:deadline}),sig);
      return accepted===true&&stamp(sig)<deadline&&stamp(signal)<deadline;
    }
    async function installInitial(value,sig){
      // This private port is called only by the existing WebAuthn registrar
      // after origin, registration, signed challenge and UV verification.
      check(first&&metadata.url===route+'/prove'&&value?.record?.revision===1&&
        matches(pin,value.authority)&&positive(value.expires));
      const expires=Math.min(deadline,value.expires);
      const issued=stamp(sig);
      check(issued<expires&&expires-issued<=ceremony);
      const bound=binding(value.record,first.leaseVersion);
      check(await store.installInitial({...value,expires},sig)===true);
      // A lost install or stage acknowledgement is never retried here.
      // The device's existing one-shot exchange still consumes the pair.
      const ttl=expires-stamp(sig);
      check(ttl>0&&stamp(signal)<expires);
      const raw=JSON.stringify([issued,expires,proof(first,bound,issued,expires)]);
      return await stageCommand(['SET',receiptKey(first.pairDigest),raw,
        'NX','PX',String(ttl)],sig)==='OK'&&stamp(sig)<expires&&stamp(signal)<expires;
    }
    return Object.freeze({authority:pin,sessionId,custody,stageCommand,authenticate,acceptBegin,
      store:Object.freeze({installInitial})});
  }

  return Object.freeze({admission:Object.freeze({approved,current}),
    enrollment:Object.freeze({enabled:true,resolveOwner})});
}
