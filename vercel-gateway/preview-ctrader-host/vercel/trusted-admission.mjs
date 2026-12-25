import {createHash} from 'node:crypto';
const opaque=x=>typeof x==='string'&&/^[\w-]{43}$/.test(x);
const host='https://tradelab-ctrader-preview-ro.vercel.app';
// Operator-only record. Its issuer must independently authenticate the owner,
// bind the app challenge and browser, and serialize ALL grant inventory changes
// through this same CAS record. No HTTP endpoint issues or refreshes approvals.
export function trustedAdmission({installation,authority,now=Date.now}={}){
  if(!opaque(installation)||typeof authority?.read!=='function'||typeof authority?.compareAndSet!=='function')
    throw Error('authority_required');
  const finishing=new WeakMap(),reserved=new WeakMap();
  async function current(signal){
    signal?.throwIfAborted();
    const raw=await authority.read(installation,signal);
    signal?.throwIfAborted();
    if(typeof raw!=='string'||raw.length>4096)return null;
    const r=JSON.parse(raw),t=now();
    if(r?.installation!==installation||r.origin!==host||r.scope!=='accounts'||r.demo!==true||
       r.ownerVerified!==true||r.installationVerified!==true||r.accountVerified!==true||
       r.passkeyUV!==true||r.runtimeQualified!==true||r.inventory!=='no_recoverable_grant'||
       (r.authorization!=='approved_new_once'&&!(r.authorization==='pending'&&reserved.get(signal)===raw))||!opaque(r.browserDigest)||!opaque(r.appChallenge)||
       !opaque(r.approvalId)||!opaque(r.epoch)||typeof r.owner!=='string'||!/^[-A-Za-z0-9_]{1,100}$/.test(r.owner)||!Number.isSafeInteger(r.account)||r.account<=0||!Number.isSafeInteger(r.issued)||
       !Number.isSafeInteger(r.expires)||r.issued>t||r.expires<=t||r.expires-r.issued>120000)return null;
    return {raw,r};
  }
  return Object.freeze({installation,
    async isQualified(signal){try{return !!await current(signal);}catch{return false;}},
    async authorizeBrowser(req,{phase,appChallenge,signal}){
      try{
        const {raw,r}=await current(signal);
        if(new URL(req.url).origin!==host||!['page','begin','finish'].includes(phase)||
           (phase!=='page'&&appChallenge!==r.appChallenge))return false;
        const values=req.headers.get('cookie')?.split(';').map(x=>x.trim())
          .filter(x=>x.startsWith('__Host-tl-owner='));
        if(values?.length!==1)return false;
        const value=values[0].slice('__Host-tl-owner='.length);
        if(!opaque(value)||createHash('sha256').update(value).digest('base64url')!==r.browserDigest)return false;
        if(phase==='finish'){
          if(finishing.has(signal)&&finishing.get(signal)!==raw)return false;
          finishing.set(signal,raw);
        }
        return true;
      }catch{return false;}
    },
    async reserveNewAuthorization(id,signal,proof){
      try{
        const {raw,r}=await current(signal);
        if(finishing.get(signal)!==raw||r.authorization!=='approved_new_once'||id!==installation||proof?.appChallenge!==r.appChallenge||proof.owner!==r.owner||
           proof.account!==r.account||proof.epoch!==r.epoch||
           proof.demo!==true||proof.permission!=='SCOPE_VIEW'||!Number.isSafeInteger(proof.expiresUtcMs)||
           proof.expiresUtcMs<=now())return null;
        // Pending survives ambiguous errors. Never retry or restore approval.
        const pending=JSON.stringify({...r,authorization:'pending'});
        finishing.delete(signal);
        const ok=await authority.compareAndSet(id,raw,pending,signal);
        if(ok===true)reserved.set(signal,pending);
        return ok===true&&now()<Math.min(r.expires,proof.expiresUtcMs)?'approved_new_once':null;
      }catch{return null;}
    },
  });
}
