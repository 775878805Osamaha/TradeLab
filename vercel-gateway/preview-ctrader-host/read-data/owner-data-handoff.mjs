import {createCipheriv,createDecipheriv,createHash,randomBytes,timingSafeEqual} from 'node:crypto';

const token43=/^[A-Za-z0-9_-]{43}$/;
const verifierPattern=/^[A-Za-z0-9._~-]{43,128}$/;
const jwt=/^[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$/;
const ns='tl-preview:{owner-data-v1}:handoff:';
const link='https://tradelab-ctrader-preview-ro.vercel.app/tradelab-preview34/ctrader-return';
const idHash=s=>createHash('sha256').update(s).digest('hex');
const compareAndDelete=[
  'if redis.call("GET",KEYS[1])~=ARGV[1] then return 0 end;',
  'return redis.call("DEL",KEYS[1])'
].join(' ');
const fail=()=>{throw Error('invalid_owner_handoff');};

export function createRedisOwnerHandoffStore({origin,token,fetcher=fetch}){
  const root=new URL(origin);
  if(root.origin!==origin||root.protocol!=='https:'||!/^[a-z0-9-]+\.upstash\.io$/.test(root.hostname)||
     typeof token!=='string'||token.length<16||/\s/.test(token))throw Error('handoff_store_config');
  async function command(parts,signal){
    const limit=AbortSignal.timeout(3000);
    const response=await fetcher(origin,{method:'POST',redirect:'error',cache:'no-store',
      headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},
      signal:signal?AbortSignal.any([signal,limit]):limit,body:JSON.stringify(parts)});
    if(!response.ok)throw Error('handoff_store_unavailable');
    const result=await response.json();
    if(!Object.hasOwn(result??{},'result')||result.error)throw Error('handoff_store_unavailable');
    return result.result;
  }
  function key(digest){
    if(typeof digest!=='string'||!/^[0-9a-f]{64}$/.test(digest))throw Error('handoff_key_invalid');
    return ns+digest;
  }
  return {
    async putOnce(digest,record,ttl,signal){
      if(!Number.isSafeInteger(ttl)||ttl<1||ttl>60000||typeof record!=='string'||record.length>1500)
        throw Error('handoff_record_invalid');
      return await command(['SET',key(digest),record,'NX','PX',String(ttl)],signal)==='OK';
    },
    read:(digest,signal)=>command(['GET',key(digest)],signal),
    async consume(digest,expected,signal){
      return await command(['EVAL',compareAndDelete,1,key(digest),expected],signal)===1;
    },
  };
}

export function createOwnerHandoff({store,encryptionKey,now=Date.now}){
  if(typeof store?.putOnce!=='function'||typeof store?.read!=='function'||typeof store?.consume!=='function'||
      !Buffer.isBuffer(encryptionKey)||encryptionKey.length!==32)throw Error('handoff_config');
  const key=Buffer.from(encryptionKey);
  function aad(id){return Buffer.from('ctrader-owner-app-handoff-v1\0'+id);}
  return {
    async publish({credential,expiresUtcMs,appChallenge,notAfter=expiresUtcMs},signal){
      const stamp=now(),expires=Math.min(expiresUtcMs,notAfter,stamp+60000);
      if(typeof credential!=='string'||credential.length>256||!jwt.test(credential)||
        !Number.isSafeInteger(expiresUtcMs)||!Number.isSafeInteger(notAfter)||expires<=stamp||typeof appChallenge!=='string'||
        !token43.test(appChallenge))fail();
      signal?.throwIfAborted();
      const ticket=randomBytes(32).toString('base64url'),id=idHash(ticket);
      const iv=randomBytes(12),cipher=createCipheriv('aes-256-gcm',key,iv);
      cipher.setAAD(aad(id));
      const encrypted=Buffer.concat([cipher.update(JSON.stringify({credential,expiresUtcMs,expires,appChallenge})),cipher.final()]);
      const raw=Buffer.concat([iv,cipher.getAuthTag(),encrypted]).toString('base64url');
      let mayHaveWritten=true;
      try{
        if(!await store.putOnce(id,raw,expires-stamp,signal)){
          mayHaveWritten=false; // A definite NX miss belongs to someone else.
          fail();
        }
        signal?.throwIfAborted();
        if(expires<=now())fail();
      }catch(error){
        // A timeout or lost response can follow a successful write. Use a
        // fresh bounded operation and delete only these exact sealed bytes.
        if(mayHaveWritten){
          try{await store.consume(id,raw,AbortSignal.timeout(3000));}catch{}
        }
        throw error;
      }
      const target=new URL(link);
      target.hash='data_ticket='+ticket; // Fragment is never sent to the server.
      return target.href;
    },
    async redeem({ticket,verifier},signal){
      if(typeof ticket!=='string'||!token43.test(ticket)||typeof verifier!=='string'||
          !verifierPattern.test(verifier))fail();
      signal?.throwIfAborted();
      const id=idHash(ticket),raw=await store.read(id,signal);
      if(typeof raw!=='string'||raw.length>1500)fail();
      let val;
      try{
        const buf=Buffer.from(raw,'base64url');
        if(buf.length<29||buf.toString('base64url')!==raw)fail();
        const decipher=createDecipheriv('aes-256-gcm',key,buf.subarray(0,12));
        decipher.setAAD(aad(id));
        decipher.setAuthTag(buf.subarray(12,28));
        val=JSON.parse(Buffer.concat([decipher.update(buf.subarray(28)),decipher.final()]).toString('utf8'));
      }catch{fail();}
      const actual=createHash('sha256').update(verifier,'ascii').digest();
      if(!Number.isSafeInteger(val?.expires)||val.expires<=now()||
         typeof val.appChallenge!=='string'||!token43.test(val.appChallenge)||
         !timingSafeEqual(actual,Buffer.from(val.appChallenge,'base64url')))fail();
      if(!await store.consume(id,raw,signal)||val.expires<=now())fail();
      return {credential:val.credential,expiresUtcMs:val.expiresUtcMs};
    },
  };
}

// Completion is only called after the trusted owner callback admission.
// A failed handoff must not leave an account session silently active.
export function createDurableOwnerDelivery({admission,handoff}){
  if(typeof admission?.completeOwnerGrant!=='function'||typeof admission?.revokeMobileSession!=='function'||
     typeof handoff?.publish!=='function'||typeof handoff?.redeem!=='function')throw Error('owner_delivery_config');
  return {
    async onVerifiedCallback(context,callback,signal){
      const grant=await admission.completeOwnerGrant(context,callback,signal,{requireAppChallenge:true});
      try{
        const target=await handoff.publish(grant,signal);
        signal?.throwIfAborted();
        return target;
      }
      catch(e){await admission.revokeMobileSession(grant.credential);throw e;}
    },
    // Existing app credentials never enter the new-grant error cleanup:
    // an uncertain ticket write cannot retire an incumbent lease.
    async resumeExisting({credential,owner,account,appChallenge,notAfter},signal){
      const confirmed=await admission.existingMobileAccess(credential,owner,account,signal);
      if(!confirmed||!Number.isSafeInteger(notAfter))return null;
      const until=Math.min(notAfter,confirmed.accessUntil);
      const location=await handoff.publish({credential,expiresUtcMs:confirmed.expires,
        appChallenge,notAfter:until},signal);
      const current=await admission.activeMobileSession(credential,signal);
      signal.throwIfAborted();
      if(!current||current.owner!==owner||current.account!==account||
         current.lease!==confirmed.lease||current.expires!==confirmed.expires)return null;
      return {location,notAfter:until};
    },
    redeem:handoff.redeem,
  };
}
