// Server-only durable session handoff. Never an endpoint by itself.
import {createHash,createHmac,randomBytes,timingSafeEqual} from 'node:crypto';
import {createRedisForegroundTicketStore} from './foreground-read-tickets.mjs';
import {composeOwnerForegroundRuntime} from './owner-foreground-runtime.mjs';
import {createDurableOwnerDelivery,createOwnerHandoff,createRedisOwnerHandoffStore} from './owner-data-handoff.mjs';

import {createOwnerDataCallback,createOwnerDataCallbackResponse} from './owner-data-callback.mjs';
import {createOwnerDataRedeem,createOwnerDataSymbols,createOwnerMobileSessionHttp} from './owner-data-http.mjs';
import {createOwnerDataStart} from './owner-data-start.mjs';
import {createOwnerDataInvitations,createRedisOwnerInvitationStore} from './owner-data-invitation.mjs';

const prefix='tl-preview:{owner-data-v1}:';
const callbackUrl='https://tradelab-ctrader-preview-ro.vercel.app/auth/ctrader/preview34/callback';
const opaque=/^[A-Za-z0-9_-]{43}$/;
const oid=/^[A-Za-z0-9_-]{1,100}$/;
const head=Buffer.from('{"alg":"HS256","typ":"TradeLabOwnerData"}').toString('base64url');
const hash=s=>createHash('sha256').update(s).digest('hex');
const positive=x=>Number.isSafeInteger(x)&&x>0;
const ownerKey=(owner,account)=>prefix+'binding:'+hash(JSON.stringify([owner,account]));
const indexKey=index=>prefix+'session:'+index;
const sessionKey=credential=>indexKey(hash(credential));
const claimKey=code=>prefix+'callback:'+hash(code);

// A single atomic Redis script publishes both indices or neither.
const publishScript=[
 'if redis.call("EXISTS",KEYS[1],KEYS[2])~=0 then return 0 end;',
 'redis.call("PSETEX",KEYS[1],ARGV[2],ARGV[1]);',
 'redis.call("PSETEX",KEYS[2],ARGV[2],ARGV[1]);return 1'
].join(' ');
const revokeScript=[
 'if redis.call("GET",KEYS[1])~=ARGV[1] then return 0 end;',
 'redis.call("DEL",KEYS[1]);',
 'if redis.call("GET",KEYS[2])==ARGV[1] then redis.call("DEL",KEYS[2]) end;return 1'
].join(' ');

export function createDurableOwnerAdmission({origin,redisToken,mobileKey,market,authorizeCallback,revalidateGrant,
    now=Date.now,fetcher=fetch}){
  const endpoint=new URL(origin);
  if(endpoint.origin!==origin||endpoint.protocol!=='https:'||
     !/^[a-z0-9-]+\.upstash\.io$/.test(endpoint.hostname)||typeof redisToken!=='string'||
     redisToken.length<16||/\s/.test(redisToken)||!Buffer.isBuffer(mobileKey)||mobileKey.length!==32||
     typeof authorizeCallback!=='function'||
     (revalidateGrant!==undefined&&typeof revalidateGrant!=='function')||
     typeof market?.exchangeAdmittedCode!=='function'||
     typeof market?.assertSessionActive!=='function'||typeof market?.revokeSession!=='function')
    throw Error('owner_data_config');
  const key=Buffer.from(mobileKey);
  const sign=value=>createHmac('sha256',key).update('owner-app-data-v1\0'+value).digest();
  function validCredential(token){
    if(typeof token!=='string'||token.length>180)return false;
    const parts=token.split('.');
    if(parts.length!==3||parts[0]!==head||!opaque.test(parts[1])||!opaque.test(parts[2]))return false;
    return timingSafeEqual(sign(parts[0]+'.'+parts[1]),Buffer.from(parts[2],'base64url'));
  }
  async function redis(command,signal){
    const budget=AbortSignal.timeout(3000);
    const r=await fetcher(origin,{method:'POST',redirect:'error',cache:'no-store',
      headers:{Authorization:'Bearer '+redisToken,'Content-Type':'application/json'},
      body:JSON.stringify(command),signal:signal?AbortSignal.any([signal,budget]):budget});
    if(!r.ok)throw Error('owner_store_unavailable');
    const body=await r.json();
    if(!Object.hasOwn(body??{},'result')||body.error)throw Error('owner_store_unavailable');
    return body.result;
  }
  function record(raw){
    if(typeof raw!=='string'||raw.length>700)return null;
    let b;
    try{b=JSON.parse(raw);}catch{return null;}
    if(typeof b?.owner!=='string'||!oid.test(b.owner)||!positive(b.account)||
       typeof b.lease!=='string'||!opaque.test(b.lease)||b.scope!=='SCOPE_VIEW'||b.demo!==true||
       !positive(b.expires)||b.expires<=now())return null;
    return b;
  }
  async function findOwnerBinding(owner,account,signal){
    if(typeof owner!=='string'||!oid.test(owner)||!positive(account))return null;
    const b=record(await redis(['GET',ownerKey(owner,account)],signal));
    return b?.owner===owner&&b.account===account?b:null;
  }
  async function session(token,signal){
    if(!validCredential(token))return null;
    const raw=await redis(['GET',sessionKey(token)],signal);
    const b=record(raw);
    if(!b||raw!==await redis(['GET',ownerKey(b.owner,b.account)],signal))return null;
    return {b,raw};
  }
  async function activeMobileSession(token,signal){
    const current=await session(token,signal);
    if(!current)return null;
    await market.assertSessionActive(current.b.lease,signal);
    signal?.throwIfAborted();
    // Recheck the authority after the market call; it may have been revoked.
    return (await session(token,signal))?.raw===current.raw?current.b:null;
  }
  // Private recovery never looks up arbitrary identifiers or rotates a token.
  // Recheck both exact indices after the broker read to fence a concurrent change.
  async function existingMobileAccess(credential,owner,account,signal){
    signal.throwIfAborted();
    const entry=await session(credential,signal);
    const b=entry?.b;
    if(!b||b.owner!==owner||b.account!==account||b.index!==hash(credential)||
       typeof market.verifiedAccessUntil!=='function')return null;
    const accessUntil=await market.verifiedAccessUntil(b.lease,String(account),signal);
    if(!positive(accessUntil)||(await session(credential,signal))?.raw!==entry.raw)return null;
    signal.throwIfAborted();
    return Math.min(accessUntil,b.expires)>now()?{lease:b.lease,expires:b.expires,accessUntil}:null;
  }
  async function revokeBinding(b,raw,index,signal){
    if(await redis(['EVAL',revokeScript,2,ownerKey(b.owner,b.account),indexKey(index),raw],signal)!==1)
      return false;
    await market.revokeSession(b.lease);
    return true;
  }
  return {
    findOwnerBinding,
    existingMobileAccess,
    activeMobileSession,
    async retireOwnerBinding(owner,account,signal){
      if(typeof owner!=='string'||!oid.test(owner)||!positive(account))return false;
      const raw=await redis(['GET',ownerKey(owner,account)],signal),b=record(raw);
      if(b?.owner!==owner||b.account!==account||typeof b.index!=='string'||!/^[a-f0-9]{64}$/.test(b.index))
        return false;
      return revokeBinding(b,raw,b.index,signal);
    },
    async readMobileSymbols(token,signal,taxonomy=false){
      const current=await activeMobileSession(token,signal);
      if(!current||typeof market.symbols!=='function')return null;
      const rows=await market.symbols(current.lease,{taxonomy,signal});
      if((await activeMobileSession(token,signal))?.lease!==current.lease)return null;
      return rows;
    },
    async readMobileSnapshot(token,symbol,signal){
      const before=await activeMobileSession(token,signal);
      if(!before||typeof market.firstFreshQuote!=='function')return null;
      const quote=await market.firstFreshQuote(before.lease,symbol,signal,{withFreshness:true});
      const after=await activeMobileSession(token,signal);
      return after?.lease===before.lease&&after.account===before.account?quote:null;
    },
    async authorizeMobileSession(token,signal){return !!await activeMobileSession(token,signal);},
    async verifyMobileBinding(token,signal,account){
      const current=await session(token,signal);
      if(!current||current.b.account!==account)return null;
      await market.assertSessionActive(current.b.lease,signal);
      signal?.throwIfAborted();
      return current.b;
    },
    async completeOwnerGrant(context,callback,signal,{requireAppChallenge=false}={}){
      // authorizeCallback MUST establish owner-only admission and exact state
      // from the registered provider callback before returning a grant.
      const g=await authorizeCallback(context,callback,signal);
      const ttl=g?.expires-now();
      if(typeof g?.owner!=='string'||!oid.test(g.owner)||!positive(g.account)||
         typeof g.code!=='string'||!/^[!-~]{1,2048}$/.test(g.code)||g.scope!=='accounts'||
         g.redirectUri!==callbackUrl||!Number.isSafeInteger(ttl)||ttl<1||ttl>600000||
         (requireAppChallenge&&(typeof g.appChallenge!=='string'||!opaque.test(g.appChallenge))))
        throw Error('owner_callback_rejected');
      if(await redis(['SET',claimKey(g.code),'1','NX','PX',String(ttl+60000)],signal)!=='OK')
        throw Error('owner_callback_claimed');
      async function requireCurrentGrant(){
        signal?.throwIfAborted();
        if(revalidateGrant!==undefined&&(await revalidateGrant(g,signal))!==true)
          throw Error('owner_callback_retired');
        signal?.throwIfAborted();
      }
      await requireCurrentGrant();
      const granted=await market.exchangeAdmittedCode({code:g.code,redirectUri:callbackUrl,
          scope:'accounts',accountId:String(g.account)});
      let pendingPublish;
      try{
        await requireCurrentGrant();
        const expires=granted.expires,liveFor=expires-now();
        if(!Number.isSafeInteger(liveFor)||liveFor<1||liveFor>30*86400000||
           typeof granted.sessionId!=='string'||!opaque.test(granted.sessionId))throw Error('owner_lease_invalid');
        const nonce=randomBytes(32).toString('base64url'), signed=head+'.'+nonce;
        const credential=signed+'.'+sign(signed).toString('base64url');
        const json=JSON.stringify({owner:g.owner,account:g.account,lease:granted.sessionId,
          scope:'SCOPE_VIEW',demo:true,expires,index:hash(credential)});
        const ownerIndex=ownerKey(g.owner,g.account),appIndex=sessionKey(credential);
        pendingPublish=['EVAL',revokeScript,2,ownerIndex,appIndex,json];
        const published=await redis(['EVAL',publishScript,2,ownerIndex,appIndex,
            json,String(liveFor)],signal);
        if(published!==1){
          if(published===0)pendingPublish=undefined;
          throw Error('owner_binding_exists');
        }
        await requireCurrentGrant();
        // Caller must deliver the app credential using a protected one-use
        // handoff, never log it or put it in a browser URL.
        return {credential,expiresUtcMs:expires,...(requireAppChallenge?{appChallenge:g.appChallenge}:{})};
      }catch(e){
        // A write can succeed without returning its receipt. Attempt only
        // the exact unpublished grant's compare-and-delete with a fresh
        // timeout, without affecting an incumbent or replacement binding.
        if(pendingPublish)await redis(pendingPublish).catch(()=>{});
        await market.revokeSession(granted.sessionId);
        throw e;
      }
    },
    async revokeMobileSession(token,signal){
      const current=await session(token,signal);
      if(!current)return false;
      return revokeBinding(current.b,current.raw,hash(token),signal);
    },
  };
}

export function composeDurableVercelOwnerData({enabled=false,market,expectedOrigin,handoffKey,...options}={}){
  if(!enabled)return composeOwnerForegroundRuntime({enabled:false,expectedOrigin});
  const admission=createDurableOwnerAdmission({...options,market});
  const store=createRedisForegroundTicketStore({origin:options.origin,token:options.redisToken,
    fetcher:options.fetcher,now:options.now});
  const delivery=handoffKey===undefined?null:createDurableOwnerDelivery({
    admission,handoff:createOwnerHandoff({store:createRedisOwnerHandoffStore({origin:options.origin,
      token:options.redisToken,fetcher:options.fetcher}),encryptionKey:handoffKey,now:options.now}),
  });
  return {...composeOwnerForegroundRuntime({enabled:true,market,store,expectedOrigin,
    verifyMobileBinding:admission.verifyMobileBinding,findOwnerBinding:admission.findOwnerBinding,now:options.now}),
    completeOwnerGrant:admission.completeOwnerGrant,revokeMobileSession:admission.revokeMobileSession,
    retireOwnerBinding:admission.retireOwnerBinding,
    ...createOwnerMobileSessionHttp({active:admission.activeMobileSession,
      revoke:admission.revokeMobileSession,snapshot:admission.readMobileSnapshot,now:options.now}),
    ...(delivery?{delivery,inspectExistingMobile:async(...args)=>!!await admission.existingMobileAccess(...args),
      redeemRequest:createOwnerDataRedeem({enabled:true,delivery,
      authorizeSession:admission.activeMobileSession,now:options.now}),
      symbolsRequest:createOwnerDataSymbols({enabled:true,readSymbols:admission.readMobileSymbols})}:{})};
}

// Assemble callback, foreground access and app redemption with one shared
// owner authority. Callsites still own the protected invitation transport.
export function composeOwnerDataBrowser({enabled=false,browser,handoffKey,authorizeInvitationIssuer,ownerConnectFactory,...options}={}){
  if(!enabled)return composeDurableVercelOwnerData(options);
  if(!Buffer.isBuffer(handoffKey)||handoffKey.length!==32)throw Error('owner_browser_handoff_config');
  if(authorizeInvitationIssuer!==undefined&&browser?.consumeOwnerInvitation!==undefined)
    throw Error('ambiguous_invitation_authority');
  const invitations=authorizeInvitationIssuer===undefined?null:createOwnerDataInvitations({
    authorizeIssuer:authorizeInvitationIssuer,now:options.now,
    store:createRedisOwnerInvitationStore({origin:options.origin,token:options.redisToken,fetcher:options.fetcher}),
  });
  const flow=createOwnerDataCallback({...browser,now:options.now,
    consumeOwnerInvitation:invitations?.consume??browser?.consumeOwnerInvitation});
  const runtime=composeDurableVercelOwnerData({...options,enabled:true,handoffKey,
    authorizeCallback:flow.authorizeCallback,revalidateGrant:flow.revalidateGrant});
  const {retireOwnerBinding,inspectExistingMobile,...applicationRuntime}=runtime;
  const ownerConnectRequest=ownerConnectFactory===undefined?undefined:ownerConnectFactory(flow,
    {inspect:inspectExistingMobile,resume:runtime.delivery.resumeExisting});
  if(ownerConnectFactory!==undefined&&typeof ownerConnectRequest!=='function')
    throw Error('owner_connect_handler_required');
  return {...applicationRuntime, issueOwnerRedirect:flow.issue,
    ...(ownerConnectRequest?{ownerConnectRequest}:{}),
    ...(invitations?{issueOwnerInvitation:invitations.issue,revokeOwnerInvitation:invitations.revoke,
      async retireOwnerSession(operator,signal){
        signal?.throwIfAborted();
        const binding=await authorizeInvitationIssuer(operator,signal);
        signal?.throwIfAborted();
        if(binding?.demo!==true||binding.permission!=='SCOPE_VIEW')return false;
        return retireOwnerBinding(binding.owner,binding.account,signal);
      }}:{}),
    startRequest:createOwnerDataStart({enabled:true,issueOwnerRedirect:flow.issue}),
    callbackRequest:createOwnerDataCallbackResponse({enabled:true,flow,delivery:runtime.delivery})};
}
