// Opaque application capabilities; no cTrader credentials leave the vault.
import { createHash, randomBytes } from 'node:crypto';
const opaque=/^[A-Za-z0-9_-]{43}$/;
const ownerId=/^[A-Za-z0-9_-]{1,100}$/;
const ns='tl-preview:foreground-view:v1:';
const validId=n=>Number.isSafeInteger(n)&&n>0;
const stableKey=t=>ns+createHash('sha256').update(t).digest('hex');

export function createForegroundTicketPorts({store,verifyOwner,verifyBinding,now=Date.now,lifetimeMs=45000}){
  if(typeof store?.read!=='function'||typeof store?.putOnce!=='function'||
     typeof verifyOwner!=='function'||typeof verifyBinding!=='function'||
     !Number.isSafeInteger(lifetimeMs)||lifetimeMs<1000||lifetimeMs>60000)throw Error('ticket_config');
  function recordOk(r,stamp){
    return r&&ownerId.test(r.owner)&&typeof r.owner==='string'&&opaque.test(r.lease)&&typeof r.lease==='string'&&
      validId(r.account)&&validId(r.symbol)&&r.scope==='SCOPE_VIEW'&&r.demo===true&&
      Number.isSafeInteger(r.expires)&&r.expires>stamp&&r.expires-stamp<=lifetimeMs;
  }
  return {
    async issue({ownerSession,account,symbol,signal}){
      // ownerSession is verified by the existing signed app admission port.
      // Scope, DEMO status, owner, broker account and vault lease are never
      // taken from unverified client fields.
      if(typeof ownerSession!=='string'||ownerSession.length<1||ownerSession.length>6144||
         !validId(account)||!validId(symbol))throw Error('owner_required');
      signal?.throwIfAborted();
      const a=await verifyOwner({ownerSession,account,symbol,signal});
      if(a?.account!==account||a.symbol!==symbol||!Number.isSafeInteger(a.expires))
        throw Error('owner_required');
      const issued=now(),expires=Math.min(issued+lifetimeMs,a.expires);
      const record={owner:a.owner,lease:a.lease,account,symbol,scope:a.scope,demo:a.demo,expires};
      if(!recordOk(record,issued)||await verifyBinding(record,signal)!==true)
        throw Error('owner_required');
      signal?.throwIfAborted();
      const ticket=randomBytes(32).toString('base64url');
      if(await store.putOnce(stableKey(ticket),JSON.stringify(record),expires,signal)!==true)
        throw Error('ticket_store_unavailable');
      signal?.throwIfAborted();
      if(expires<=now())throw Error('ticket_expired');
      return {ticket,expiresUtcMs:expires,symbol};
    },
    async authorize({ticket,symbol,signal}){
      if(typeof ticket!=='string'||!opaque.test(ticket)||!validId(symbol))return null;
      signal?.throwIfAborted();
      const raw=await store.read(stableKey(ticket),signal);
      signal?.throwIfAborted();
      if(typeof raw!=='string'||raw.length>1024)return null;
      let r;
      try{r=JSON.parse(raw);}catch{return null;}
      if(!recordOk(r,now())||r.symbol!==symbol||await verifyBinding(r,signal)!==true)return null;
      signal?.throwIfAborted();
      if(!recordOk(r,now()))return null;
      // This result remains server-side and must never be an HTTP response.
      return {lease:r.lease};
    },
  };
}

export function createRedisForegroundTicketStore({origin,token,fetcher=fetch,now=Date.now}){
  const endpoint=new URL(origin);
  if(endpoint.origin!==origin||endpoint.protocol!=='https:'||
     !/^[a-z0-9-]+\.upstash\.io$/.test(endpoint.hostname)||typeof token!=='string'||
     token.length<16||token.length>4096||/\s/.test(token))throw Error('ticket_store_configuration');
  async function call(command,signal){
    const budget=AbortSignal.timeout(2500);
    const active=signal?AbortSignal.any([signal,budget]):budget;
    active.throwIfAborted();
    const r=await fetcher(origin,{method:'POST',redirect:'error',cache:'no-store',
      headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},
      body:JSON.stringify(command),signal:active});
    active.throwIfAborted();
    if(!r.ok)throw Error('ticket_store_unavailable');
    const body=await r.json();
    active.throwIfAborted();
    if(!Object.hasOwn(body??{},'result')||body.error)throw Error('ticket_store_unavailable');
    return body.result;
  }
  return {
    async read(key,signal){
      if(!key.startsWith(ns)||!/^[a-f0-9]{64}$/.test(key.slice(ns.length)))throw Error('ticket_key_invalid');
      const raw=await call(['GET',key],signal);
      if(raw!==null&&typeof raw!=='string')throw Error('ticket_store_unavailable');
      return raw;
    },
    async putOnce(key,value,expires,signal){
      const ttl=expires-now();
      if(!key.startsWith(ns)||!/^[a-f0-9]{64}$/.test(key.slice(ns.length))||
         !Number.isSafeInteger(ttl)||ttl<1||ttl>60000||
         typeof value!=='string'||value.length>1024)throw Error('ticket_store_invalid');
      const r=await call(['SET',key,value,'PX',String(ttl),'NX'],signal);
      if(r!=='OK'&&r!==null)throw Error('ticket_store_unavailable');
      return r==='OK';
    },
  };
}
