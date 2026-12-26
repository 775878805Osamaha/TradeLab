import {createHash} from 'node:crypto';
const opaque=x=>typeof x==='string'&&/^[\w-]{43}$/.test(x)&&
  Buffer.from(x,'base64url').toString('base64url')===x;
const host='https://tradelab-ctrader-preview-ro.vercel.app';
const digest=x=>createHash('sha256').update(x).digest('base64url');

// Operator-only. The host authenticates the owner, verifies the installation
// independently, and serializes inventory changes through this same CAS row.
// No browser, environment flag or HTTP parameter selects an authorization mode.
export function trustedAdmission({installation,authority,mode='new',now=Date.now}={}){
  const resume=mode==='resume';
  if(!['new','resume'].includes(mode)||typeof installation!=='string'||!/^[-\w]{43}$/.test(installation)||
     typeof authority?.read!=='function'||typeof authority?.compareAndSet!=='function'||
     (resume&&(typeof authority.loadExistingCredential!=='function'||
               typeof authority.verifyConnectionBinding!=='function')))throw Error('authority_required');
  const finishing=new WeakMap(),reserved=new WeakMap(),bindings=new WeakMap();
  const decision=resume?'approved_resume_once':'approved_new_once';
  const pendingState=resume?'resume_pending':'pending';
  async function current(signal){
    signal?.throwIfAborted();
    const raw=await authority.read(installation,signal);
    signal?.throwIfAborted();
    if(typeof raw!=='string'||raw.length>4096)return null;
    const r=JSON.parse(raw),t=now();
    if(r?.installation!==installation||r.origin!==host||r.scope!=='accounts'||r.demo!==true||
       r.ownerVerified!==true||r.installationVerified!==true||r.accountVerified!==true||
       r.passkeyUV!==true||r.runtimeQualified!==true||
       r.inventory!==(resume?'existing_attested':'no_recoverable_grant')||
       (r.authorization!==decision&&!(r.authorization===pendingState&&reserved.get(signal)===raw))||
       !opaque(r.browserDigest)||!opaque(r.approvalId)||!opaque(r.epoch)||
       typeof r.owner!=='string'||!/^[-A-Za-z0-9_]{1,100}$/.test(r.owner)||
       !Number.isSafeInteger(r.account)||r.account<=0||!Number.isSafeInteger(r.issued)||
       !Number.isSafeInteger(t)||!Number.isSafeInteger(r.expires)||
       r.issued>t||r.expires<=t||r.expires-r.issued>120000)return null;
    if(resume&&(!opaque(r.credentialDigest)||!opaque(installation)))return null;
    // Only independently approved recovery may wait for the fresh EP39 PKCE
    // digest. An absent field, a null new-grant challenge or a malformed pin fails.
    if(!opaque(r.appChallenge)&&!(resume&&r.authorization===decision&&r.appChallenge===null))return null;
    return {raw,r};
  }
  async function credential(r,signal){
    const value=await authority.loadExistingCredential(r.approvalId,signal);
    signal.throwIfAborted();
    return typeof value==='string'&&value.length<=180&&digest(value)===r.credentialDigest?value:null;
  }
  async function authorizeBrowser(req,{phase,appChallenge,signal}){
    try{
      const {raw,r}=await current(signal);
      if(new URL(req.url).origin!==host||!['page','begin','finish'].includes(phase))return false;
      const values=req.headers.get('cookie')?.split(';').map(x=>x.trim())
        .filter(x=>x.startsWith('__Host-tl-owner='));
      if(values?.length!==1)return false;
      const value=values[0].slice('__Host-tl-owner='.length);
      if(!opaque(value)||digest(value)!==r.browserDigest)return false;
      if(phase==='page')return r.authorization===decision;
      if(!opaque(appChallenge))return false;
      if(resume){
        if(r.appChallenge===null?phase!=='begin':appChallenge!==r.appChallenge)return false;
        // A browser-supplied digest alone must never claim a device. The
        // verifier checks a separate installation receipt for this connection.
        const expected=Object.freeze({origin:host,installation,appChallenge,
          browserDigest:r.browserDigest,approvalId:r.approvalId,epoch:r.epoch,
          owner:r.owner,account:r.account,credentialDigest:r.credentialDigest});
        // A bound row may be reloaded on another instance. Independently
        // revalidate the same receipt at least once per request, even then.
        const receipt=bindings.get(signal)??await authority.verifyConnectionBinding(expected,signal);
        signal.throwIfAborted();
        if(!receipt||Object.keys(expected).some(k=>expected[k]!==receipt[k])||
           !Number.isSafeInteger(receipt.expires)||receipt.expires<=now()||r.expires<=now())return false;
        bindings.set(signal,Object.freeze({...expected,expires:receipt.expires}));
        if(r.appChallenge===null){
          const bound=JSON.stringify({...r,appChallenge,expires:Math.min(r.expires,receipt.expires)});
          return await authority.compareAndSet(installation,raw,bound,signal)===true&&
            (await current(signal))?.raw===bound;
        }
        if(receipt.expires<r.expires)return false;
      }
      if(appChallenge!==r.appChallenge)return false;
      if(phase==='finish'){
        if(finishing.has(signal)&&finishing.get(signal)!==raw)return false;
        finishing.set(signal,raw);
      }
      return true;
    }catch{return false;}
  }
  async function reserve(id,signal,proof){
    const {raw,r}=await current(signal);
    if(finishing.get(signal)!==raw||r.authorization!==decision||id!==installation||
       !opaque(r.appChallenge)||proof?.appChallenge!==r.appChallenge||proof.owner!==r.owner||
       proof.account!==r.account||proof.epoch!==r.epoch||proof.demo!==true||
       proof.permission!=='SCOPE_VIEW'||!Number.isSafeInteger(proof.expiresUtcMs)||
       proof.expiresUtcMs<=now())return null;
    const expires=Math.min(r.expires,proof.expiresUtcMs);
    const pending=JSON.stringify({...r,authorization:pendingState,expires});
    finishing.delete(signal);
    // Ambiguous writes stay fenced. No automatic retry or fallback to OAuth.
    if(await authority.compareAndSet(id,raw,pending,signal)!==true)return null;
    reserved.set(signal,pending);
    if((await current(signal))?.raw!==pending)return null;
    return {...r,expires};
  }
  const common={installation,authorizeBrowser};
  if(!resume)return Object.freeze({...common,
    async isQualified(signal){try{return !!await current(signal);}catch{return false;}},
    async reserveNewAuthorization(id,signal,proof){
      try{return await reserve(id,signal,proof)?decision:null;}catch{return null;}
    },
  });
  return Object.freeze({...common,resumeOnly:true,
    async isQualified(signal,inspect){
      try{
        const {raw,r}=await current(signal);
        const value=await credential(r,signal);
        return !!value&&await inspect(value,r.owner,r.account,signal)===true&&
          (await current(signal))?.raw===raw;
      }catch{return false;}
    },
    async reserveExisting(id,signal,proof){
      try{
        const row=await reserve(id,signal,proof);
        if(!row)return null;
        const value=await credential(row,signal);
        if(!value||(await current(signal))?.raw!==reserved.get(signal))return null;
        return {credential:value,expires:row.expires};
      }catch{return null;}
    },
  });
}
