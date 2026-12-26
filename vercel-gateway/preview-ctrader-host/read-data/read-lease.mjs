import {createHash,createCipheriv,createDecipheriv,randomBytes} from 'node:crypto';
const idOk=s=>typeof s==='string'&&/^[A-Za-z0-9_-]{43}$/.test(s);
const nonce=()=>randomBytes(32).toString('base64url');
const failure=code=>{throw new Error(code)};
const token=s=>typeof s==='string'&&s.length>0&&s.length<=2048&&/^[!-~]+$/.test(s);
const scope=s=>s===0||s==='0'||s==='SCOPE_VIEW';
const rawAccount=s=>typeof s==='string'&&/^[1-9][0-9]{0,15}$/.test(s)&&Number.isSafeInteger(Number(s));

export async function requestRefresh({clientId,clientSecret,refresh,fetcher=fetch,now=Date.now}) {
  if(!token(clientId)||!token(clientSecret)||!token(refresh))failure('refresh_config');
  const url=new URL('https://openapi.ctrader.com/apps/token');
  url.search=new URLSearchParams({grant_type:'refresh_token',refresh_token:refresh,client_id:clientId,client_secret:clientSecret});
  try {
    const res=await fetcher(url,{redirect:'error',cache:'no-store',signal:AbortSignal.timeout(6500),
      headers:{Accept:'application/json'}});
    if(!res.ok)failure('refresh_failed');
    const msg=await res.json(), seconds=Number(msg.expiresIn);
    if(msg.errorCode||!token(msg.accessToken)||!token(msg.refreshToken)||!Number.isSafeInteger(seconds)||
       seconds<=0||seconds>90*86400)failure('refresh_failed');
    return {access:msg.accessToken,refresh:msg.refreshToken,until:now()+seconds*1000};
  } catch { failure('refresh_failed'); }
}

// Redis only sees authenticated ciphertext. A refresh reservation overwrites the old
// token before contacting the provider; an ambiguous/crashed exchange is never retried.
export function createReadLeaseVault({key,store,attest,refresh,now=Date.now,lifeMs=30*86400000,refreshEarlyMs=60000,existingAccessOnly=false}){
  if(typeof existingAccessOnly!=='boolean'||!Buffer.isBuffer(key)||key.length!==32||!Number.isSafeInteger(lifeMs)||lifeMs<1000||
     lifeMs>30*86400000||!Number.isSafeInteger(refreshEarlyMs)||refreshEarlyMs<0)failure('vault_config');
  const secret=Buffer.from(key);
  const aad=id=>Buffer.from('tradelab.ctrader.demo.view.v1\0'+id);
  function seal(id,msg){
    const iv=randomBytes(12),c=createCipheriv('aes-256-gcm',secret,iv);
    c.setAAD(aad(id));
    const ct=Buffer.concat([c.update(JSON.stringify(msg),'utf8'),c.final()]);
    return Buffer.concat([iv,c.getAuthTag(),ct]).toString('base64url');
  }
  function open(id,blob){
    try {
      if(typeof blob!=='string'||blob.length>9000)failure('vault_corrupt');
      const x=Buffer.from(blob,'base64url');if(x.length<29||x.toString('base64url')!==blob)failure('vault_corrupt');
      const d=createDecipheriv('aes-256-gcm',secret,x.subarray(0,12));
      d.setAAD(aad(id));d.setAuthTag(x.subarray(12,28));
      return JSON.parse(Buffer.concat([d.update(x.subarray(28)),d.final()]).toString('utf8'));
    } catch { failure('vault_corrupt'); }
  }
  function validate(grant){
    if(!grant||!token(grant.access)||!token(grant.refresh)||!Number.isSafeInteger(grant.until)||
       grant.until<=now()||grant.until>now()+90*86400000)failure('invalid_grant');
    return {access:grant.access,refresh:grant.refresh,until:grant.until};
  }
  async function verify(grant,accountId){
    const a=await attest(grant.access);
    if(!a||!scope(a.permissionScope)||!Array.isArray(a.accounts)||a.accounts.length!==1||a.accounts.some(x=>x?.isLive!==false||!rawAccount(x?.accountId))||
       !a.accounts.some(x=>x.accountId===accountId))failure('view_only_not_attested');
  }
  async function admit({grant,accountId}){
    if(existingAccessOnly)failure('existing_access_only');
    if(!rawAccount(accountId))failure('invalid_account');
    const g=validate(grant);await verify(g,accountId);validate(g);
    const id=nonce(),ends=now()+lifeMs;
    if(!await store.compareAndSet(id,null,seal(id,{kind:'ready',accountId,ends,...g}),ends))failure('store_conflict');
    return {sessionId:id,expires:ends};
  }
  async function use(id,op,signal){
    if(!idOk(id)||typeof op!=='function')failure('invalid_session');
    signal?.throwIfAborted();
    const old=await store.read(id,signal);
    signal?.throwIfAborted();
    if(old==null)failure('session_missing');
    const saved=open(id,old);
    if(saved.kind!=='ready'||!rawAccount(saved.accountId)||!Number.isSafeInteger(saved.ends)||saved.ends<=now())
      failure('reauthorization_required');
    if(saved.until-now()>refreshEarlyMs) return op({access:saved.access,accountId:saved.accountId});
    // A resume approval never authorizes consuming the refresh token. Stop
    // before reservation so neither a timeout nor a retry can alter the lease.
    if(existingAccessOnly)failure('existing_access_only');
    const pending=seal(id,{kind:'refreshing',ends:saved.ends,rotation:nonce()});
    if(!await store.compareAndSet(id,old,pending,saved.ends))failure('retry_session_read');
    let refreshed;
    try {
      refreshed=validate(await refresh(saved.refresh));
      if(refreshed.refresh===saved.refresh)failure('refresh_not_rotated');
      await verify(refreshed,saved.accountId);validate(refreshed);
      if(saved.ends<=now())failure('reauthorization_required');
      const fresh=seal(id,{kind:'ready',accountId:saved.accountId,ends:saved.ends,...refreshed});
      if(!await store.compareAndSet(id,pending,fresh,saved.ends))failure('session_retired');
    } catch {
      // Do not delete or restore another process's data, even on provider timeout.
      if(saved.ends>now())try {await store.compareAndSet(id,pending,seal(id,{kind:'revoked',ends:saved.ends}),saved.ends);}catch{}
      failure('reauthorization_required');
    }
    // Once rotation owns the durable fence it must finish even if its
    // initiating reader leaves. The cancelled caller may not read the broker.
    signal?.throwIfAborted();
    return op({access:refreshed.access,accountId:saved.accountId});
  }
  async function active(id,signal){
    if(!idOk(id))failure('invalid_session');
    signal?.throwIfAborted();
    const blob=await store.read(id,signal);
    signal?.throwIfAborted();
    if(!blob)failure('session_missing');
    const saved=open(id,blob);
    if(saved.kind!=='ready'||saved.ends<=now())failure('reauthorization_required');
    if(existingAccessOnly&&(!Number.isSafeInteger(saved.until)||saved.until-now()<=refreshEarlyMs))
      failure('existing_access_only');
  }
  async function revoke(id){
    if(!idOk(id))failure('invalid_session');
    for(let n=0;n<3;n++){
      const blob=await store.read(id);
      if(!blob)return false;
      const saved=open(id,blob);
      if(saved.kind==='revoked'||saved.ends<=now())return false;
      if(await store.compareAndSet(id,blob,seal(id,{kind:'revoked',ends:saved.ends}),saved.ends))return true;
    }
    failure('retry_session_read');
  }
  // Private operator only. Never refresh, return credentials or issue OAuth.
  async function inspect(id,accountId,signal,storedOnly=false){
    if(!idOk(id)||!rawAccount(accountId))return 'unknown';
    try{
      signal?.throwIfAborted();
      const blob=await store.read(id,signal);
      signal?.throwIfAborted();
      if(blob===null)return 'missing';
      const row=open(id,blob);
      if(row.kind!=='ready'||row.accountId!==accountId||
         !Number.isSafeInteger(row.ends)||row.ends<=now())return 'unknown';
      if(!Number.isSafeInteger(row.until)||!token(row.access)||!token(row.refresh))return 'unknown';
      if(row.until<=now())return 'expired_refresh_unverified';
      if(storedOnly)return row.until-now()<=refreshEarlyMs?'renewal_margin':'present_unverified';
      await verify(row,accountId);
      if(await store.read(id,signal)!==blob||row.ends<=now()||row.until<=now())return 'unknown';
      signal?.throwIfAborted();
      // Commit to one authenticated lease generation, even if an account is
      // rebound with the same expiry. Only a nested digest goes into a stage.
      return {accessUntil:Math.min(row.until-(existingAccessOnly?refreshEarlyMs:0),row.ends),
        expires:Math.min(row.until-Math.max(refreshEarlyMs,60000),row.ends),
        version:createHash('sha256').update('registration-v1\0'+id+'\0'+blob).digest('base64url')};
    }catch{return 'unknown';}
  }
  async function inspectExisting(id,accountId,signal){
    const result=await inspect(id,accountId,signal);
    return typeof result==='string'?result:'access_attested_refresh_unverified';
  }
  async function verifiedAccessUntil(id,accountId,signal){
    const result=await inspect(id,accountId,signal);
    return result?.accessUntil>now()?result.accessUntil:null;
  }
  async function verifiedAccessWindow(id,accountId,signal){
    const row=await inspect(id,accountId,signal);
    return row?.expires>now()?Object.freeze({version:row.version,expires:row.expires}):null;
  }
  // A trusted reference can be inventoried without contacting cTrader.
  // Missing means only this reference. It can never authorize enrollment.
  const inspectStored=(id,accountId,signal)=>inspect(id,accountId,signal,true);
  return {admit,use,active,revoke,inspectExisting,verifiedAccessUntil,verifiedAccessWindow,inspectStored};
}

const casLua="local v=redis.call('GET',KEYS[1]); if ARGV[1]=='absent' then if v then return 0 end elseif v~=ARGV[2] then return 0 end; redis.call('SET',KEYS[1],ARGV[3],'PX',ARGV[4]); return 1";
export function createRedisVaultStore({origin,token:bearer,fetcher=fetch,now=Date.now,partition}) {
  const u=new URL(origin);
  if(u.origin!==origin||u.protocol!=='https:'||!/^[a-z0-9-]+\.upstash\.io$/.test(u.hostname)||
     !token(bearer)||bearer.length<16)failure('vault_store_config');
  if(!['legacy','ep39-preview-b'].includes(partition))failure('vault_partition');
  const prefix=partition==='legacy'?'tl-preview:demo-view-vault:':'tl-preview:ep39-b:demo-view-vault:';
  const k=id=>idOk(id)?prefix+id:failure('invalid_session');
  async function cmd(command,signal){
    const limit=AbortSignal.timeout(3000);
    const requestSignal=signal?AbortSignal.any([signal,limit]):limit;
    try{
      requestSignal.throwIfAborted();
      const res=await fetcher(origin,{method:'POST',redirect:'error',cache:'no-store',
        headers:{Authorization:'Bearer '+bearer,'Content-Type':'application/json'},
        body:JSON.stringify(command),signal:requestSignal});
      if(!res.ok)failure('vault_store_unavailable');
      const body=await res.json();
      requestSignal.throwIfAborted();
      if(!body||Object.keys(body).length!==1||!Object.hasOwn(body,'result'))failure('vault_store_unavailable');
      return body.result;
    }catch{signal?.throwIfAborted();failure('vault_store_unavailable');}
  }
  return {
    async read(id,signal){const r=await cmd(['GET',k(id)],signal);if(r!==null&&typeof r!=='string')failure('vault_store_unavailable');return r;},
    async compareAndSet(id,expected,newBlob,expires){
      const ttl=expires-now();
      if(!Number.isSafeInteger(ttl)||ttl<=0||ttl>30*86400000||
         (expected!==null&&(typeof expected!=='string'||expected.length>9000))||
         typeof newBlob!=='string'||newBlob.length>9000)failure('vault_store_write');
      if(partition==='ep39-preview-b'){
        const condition=expected===null?['NX']:['IFEQ',expected];
        const reply=await cmd(['SET',k(id),newBlob,...condition,'PX',String(ttl)]);
        if(reply!=='OK'&&reply!==null)failure('vault_store_unavailable');
        return reply==='OK';
      }
      const r=await cmd(['EVAL',casLua,'1',k(id),expected===null?'absent':'present',expected??'',newBlob,String(ttl)]);
      if(r!==0&&r!==1)failure('vault_store_unavailable');
      return r===1;
    },
  };
}
