// Source-only. No env selection, OAuth, refresh, credential inventory or public operator.
import {createHash,createHmac,randomBytes,timingSafeEqual} from 'node:crypto';
import {readEp40Json} from './ep40-body.mjs';
import {fixedOrigin} from './ep40-attestation.mjs';
import {identityPrefix} from '../../scripts/private-registration/identity-stages.mjs';
import {privatePasskeyAuthority} from '../../scripts/owner-passkey-enroll.mjs';
import {protectedRegistration} from '../../scripts/private-registration/protected-registration.mjs';

const requireState=ok=>{if(!ok)throw Error('device_unavailable')};
const nonce=()=>randomBytes(32).toString('base64url');
const opaque=s=>typeof s==='string'&&/^[\w-]{43}$/.test(s)&&Buffer.from(s,'base64url').toString('base64url')===s;
const sha=s=>createHash('sha256').update(s).digest('base64url');
const exact=(obj,...fields)=>obj&&typeof obj==='object'&&!Array.isArray(obj)&&
  Object.keys(obj).length===fields.length&&fields.every(k=>Object.hasOwn(obj,k));
const ttl=120000;
const headers={'Cache-Control':'no-store','Referrer-Policy':'no-referrer','X-Content-Type-Options':'nosniff'};
const reject=()=>new Response(null,{status:403,headers});
const base=fixedOrigin+'/auth/ctrader/ep40/';

// command is the existing identity-only port. HMAC binds each row to its key,
// so a record cannot be moved to another lane. The authoritative private
// inventory must also check server-side revocation on every read.
export function ep40Device({command,macKey,verifyDevice,admission,now=Date.now}){
  requireState(Buffer.isBuffer(macKey)&&macKey.length===32&&
    [command,verifyDevice,admission?.current,admission?.approved].every(f=>typeof f==='function'));
  const key=Buffer.from(macKey);
  const mac=(...data)=>createHmac('sha256',key).update(JSON.stringify(['ep40.v1',...data])).digest('base64url');
  const tag=(lane,id)=>identityPrefix+'ep40:'+lane+':'+sha(id);
  const live=x=>Number.isSafeInteger(x?.expires)&&x.expires>now();
  const encode=(k,row)=>JSON.stringify([row,mac(k,row)]);
  async function read(k,signal){
    const raw=await command(['GET',k],signal);
    requireState(typeof raw==='string'&&raw.length<=4096);
    const [row,seal]=JSON.parse(raw);
    requireState(opaque(seal)&&timingSafeEqual(Buffer.from(seal),Buffer.from(mac(k,row)))&&live(row));
    return {raw,row};
  }
  async function insert(k,row,signal){
    const left=row.expires-now();
    requireState(left>0&&await command(['SET',k,encode(k,row),'NX','PX',String(left)],signal)==='OK'&&live(row));
  }
  async function replace(k,raw,row,signal){
    requireState(live(row)&&await command(['SET',k,encode(k,row),'IFEQ',raw,'KEEPTTL'],signal)==='OK'&&live(row));
  }
  async function consume(k,entry,signal){
    await replace(k,entry.raw,{used:true,expires:entry.row.expires},signal);
  }
  function validateApproval(a,pair){
    const authority=privatePasskeyAuthority(a);
    requireState(authority&&a.installation===pair.keyId&&a.appChallenge===pair.appChallenge&&
      a.pairDigest===pair.pairDigest&&a.ownerVerified===true&&a.passkeyUV===true&&
      a.demoVerified===true&&a.inventoryVerified===true&&opaque(a.lease)&&live(a));
    // A qualified EP40 authority also pins its exact credential generation
    // and verified lease. active() rechecks all persisted fields on every use.
    if(a.admissionBinding!==undefined)requireState(opaque(a.admissionBinding));
    return {...authority,lease:a.lease,...a.admissionBinding===undefined?{}:
      {admissionBinding:a.admissionBinding}};
  }
  // This trusted function is used by the private authenticated browser host.
  // No authority, registration URL or key can be supplied by the app.
  async function registration(handle,ports,signal){
    requireState(opaque(handle));
    const {row}=await read(tag('pair',handle),signal);
    requireState(!row.used&&row.pairDigest===sha(handle)&&ports.authority.installation===row.keyId);
    return protectedRegistration({...ports,appChallenge:row.appChallenge,now,
      async authenticate(request,sig){
        const a=await ports.authenticate(request,sig);
        const latest=await read(tag('pair',handle),sig);
        requireState(!latest.row.used&&latest.row.keyId===row.keyId&&live(row)&&
          (a.initialChallenge===undefined||a.initialChallenge===row.initialChallenge)&&
          a.pairDigest===row.pairDigest&&a.inventoryVerified===true&&a.installation===row.keyId);
        return {...a,expires:Math.min(a.expires,row.expires)};
      }});
  }
  async function active(row,signal){
    requireState(live(row)&&!row.revoked&&row.pin&&row.pin.installation===row.keyId);
    const a=await admission.current({...row.pin},signal);
    const validated=privatePasskeyAuthority(a);
    requireState(validated&&Object.entries(row.pin).every(([field,value])=>a[field]===value)&&
      a.inventoryVerified===true&&a.passkeyActive===true&&a.demoVerified===true&&live(a)&&live(row));
    signal?.throwIfAborted();
    return a.expires;
  }
  // The opaque bearer expires early. Rotation/revocation invalidates it for
  // all consumers using this authority, including tickets and balance reads.
  async function authorize(credential,signal){
    requireState(typeof credential==='string'&&credential.length<=180);
    const parts=credential.split('.');
    requireState(parts.length===3&&parts.every(opaque));
    return authorizeTicket({installation:parts[0],digest:sha(credential)},signal);
  }
  // Only a trusted ticket store can supply this internal binding.
  async function authorizeTicket({installation,digest},signal){
    requireState(opaque(installation)&&opaque(digest));
    const family=tag('family',installation);
    const {row,raw}=await read(family,signal);
    requireState(row.bearer===digest&&row.keyId===installation&&row.until>now());
    const end=await active(row,signal);
    // A concurrent disconnect or resume may finish while independent
    // inventory verification is in flight. Never publish the old grant.
    const latest=await read(family,signal);
    signal?.throwIfAborted();
    requireState(latest.raw===raw&&end>=row.until&&row.until>now());
    return {owner:row.pin.owner,account:row.pin.account,lease:row.pin.lease,expires:row.until,
      scope:'SCOPE_VIEW',demo:true,installation:row.keyId};
  }
  async function issue(row,previous,signal){
    const until=Math.min(await active(row,signal),row.expires,now()+600000);
    const reference=nonce(),salt=nonce();
    const token=[row.keyId,salt,mac('bearer',salt,row.keyId,until)].join('.');
    const next={...row,ref:sha(reference),bearer:sha(token),until};
    const k=tag('family',row.keyId);
    if(previous)await replace(k,previous,next,signal);
    else await insert(k,next,signal);
    await authorize(token,signal);
    return {sessionToken:token,reference,expiresUtcMs:until,accountId:row.pin.account,
      scope:'accounts',permission:'read_only',demo:true};
  }
  async function exchange({handle,verifier},signal){
    requireState(opaque(handle)&&opaque(verifier));
    const k=tag('pair',handle),entry=await read(k,signal), pair=entry.row;
    requireState(!pair.used&&pair.appChallenge===sha(verifier)&&pair.pairDigest===sha(handle));
    const a=await admission.approved({...pair},signal);
    if(a===null&&live(pair))return {status:'pending'};
    const pin=validateApproval(a,pair);
    await consume(k,entry,signal);
    return issue({keyId:pair.keyId,pin,initialChallenge:pair.initialChallenge,
      expires:Math.min(a.expires,now()+86400000)},null,signal);
  }
  async function dispatch(path,x,signal){
    if(path===base+'exchange'){
      requireState(exact(x,'handle','verifier'));
      return exchange(x,signal);
    }
    const {operation,appChallenge,reference,proof,challenge}=x;
    const pair=operation==='pair', start=path===base+'challenge';
    requireState((start||path===base+'proof')&&['pair','resume','disconnect'].includes(operation)&&
      opaque(appChallenge)&&(pair||opaque(reference))&&exact(x,'operation','appChallenge',
        ...pair?[]:['reference'],...start?[]:['challenge','proof']));
    const ref=pair?null:sha(reference);
    if(start){
      const fresh=nonce();
      await insert(tag('nonce',fresh),{operation,appChallenge,ref,expires:now()+ttl},signal);
      return {challenge:fresh};
    }
    requireState(opaque(challenge)&&exact(proof,'chain','signature','keyId')&&opaque(proof.keyId));
    const k=tag('nonce',challenge),entry=await read(k,signal);
    requireState(entry.row.operation===operation&&entry.row.appChallenge===appChallenge&&entry.row.ref===ref);
    const family=tag('family',proof.keyId);
    const existing=pair?null:await read(family,signal);
    if(existing)requireState(existing.row.ref===ref&&existing.row.keyId===proof.keyId);
    const initialChallenge=pair?challenge:existing.row.initialChallenge;
    const keyId=await verifyDevice({operation,challenge,appChallenge,proof,initialChallenge});
    requireState(keyId===proof.keyId&&live(entry.row));
    await consume(k,entry,signal);
    if(pair){
      const handle=nonce();
      await insert(tag('pair',handle),{initialChallenge,keyId,appChallenge,pairDigest:sha(handle),
        expires:now()+ttl},signal);
      return {handle};
    }
    if(operation==='disconnect'){
      // A lost acknowledgement is safe to retry with a fresh signed nonce.
      if(!existing.row.revoked)await replace(family,existing.raw,
        {keyId,ref,initialChallenge,revoked:true,expires:existing.row.expires},signal);
      return {disconnected:true};
    }
    return issue(existing.row,existing.raw,signal);
  }
  async function http(req){
    try{
      const h=req.headers;
      requireState(req.method==='POST'&&['challenge','proof','exchange'].some(s=>req.url===base+s)&&
        /^application\/json(; charset=utf-8)?$/i.test(h.get('content-type'))&&
        !['cookie','authorization','origin','content-encoding'].some(k=>h.has(k)));
      const signal=AbortSignal.any([req.signal,AbortSignal.timeout(10000)]);
      const result=await dispatch(req.url,await readEp40Json(req,signal,36000),signal);
      signal.throwIfAborted();
      return Response.json(result,{headers});
    }catch{return reject()}
  }
  return Object.freeze({http,authorize,authorizeTicket,registration});
}
