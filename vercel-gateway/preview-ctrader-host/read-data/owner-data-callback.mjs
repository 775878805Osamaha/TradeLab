// Server-only binding of an already admitted owner and app proof to cTrader
// OAuth state. Owner invitation issuance/consumption is a separate boundary.
import {createHmac,randomBytes,timingSafeEqual} from 'node:crypto';

const origin='https://tradelab-ctrader-preview-ro.vercel.app';
const callbackPath='/auth/ctrader/preview34/callback';
const redirectUri=origin+callbackPath;
const cookieName='__Host-tl-ct-owner-data';
const opaque=/^[A-Za-z0-9_-]{43}$/;
const ownerId=/^[A-Za-z0-9_-]{1,100}$/;
const same=(a,b)=>a.length===b.length&&timingSafeEqual(Buffer.from(a,'ascii'),Buffer.from(b,'ascii'));
const clearCookie=cookieName+'=; Max-Age=0; Path=/; Secure; HttpOnly; SameSite=Lax';
const bounded=(value,pattern)=>typeof value==='string'&&pattern.test(value);

export function createOwnerDataCallback({clientId,key,consumeOwnerInvitation,passkeyAuthority,now=Date.now}){
  if(!bounded(clientId,/^46509_[A-Za-z0-9_-]{1,120}$/)||!Buffer.isBuffer(key)||key.length!==32||
     typeof consumeOwnerInvitation!=='function'||
     (passkeyAuthority!==undefined&&(typeof passkeyAuthority?.consumeProof!=='function'||
       typeof passkeyAuthority?.revalidateBinding!=='function')))throw Error('owner_data_callback_config');
  const secret=Buffer.from(key);
  const issuedGrants=new WeakMap();
  const mac=value=>createHmac('sha256',secret).update('tradelab-owner-data-browser-v1\0'+value).digest('base64url');
  const encode=v=>Buffer.from(JSON.stringify(v)).toString('base64url');
  function validBinding(v){
    return bounded(v?.owner,ownerId)&&Number.isSafeInteger(v?.account)&&v.account>0&&
      Number.isSafeInteger(v.expires)&&v.expires>now()&&v.expires<=now()+300000&&
      bounded(v?.challenge,opaque)&&bounded(v?.state,opaque)&&
      (!Object.hasOwn(v,'ownerEpoch')||bounded(v.ownerEpoch,opaque));
  }
  function redirect(value){
    if(!validBinding(value))return null;
    const encoded=encode(value);
    const target=new URL('https://id.ctrader.com/my/settings/openapi/grantingaccess/');
    target.search=new URLSearchParams({client_id:clientId,redirect_uri:redirectUri,scope:'accounts',
      product:'web',state:value.state});
    return {location:target.href,setCookie:cookieName+'='+encoded+'.'+mac(encoded)+
      '; Max-Age='+Math.ceil((value.expires-now())/1000)+'; Path=/; Secure; HttpOnly; SameSite=Lax'};
  }
  return {
    clearCookie,
    async issue(context,{challenge,invite},signal){
      if(!bounded(challenge,opaque)||!bounded(invite,opaque))return null;
      signal?.throwIfAborted();
      const a=await consumeOwnerInvitation(context,{invite,challenge},signal);
      const value={owner:a?.owner,account:a?.account,expires:Math.min(a?.expiresUtcMs,now()+300000),
        challenge,state:randomBytes(32).toString('base64url')};
      signal?.throwIfAborted();
      if(a?.demo!==true||a?.permission!=='SCOPE_VIEW'||a?.challenge!==challenge||!validBinding(value))return null;
      return redirect(value);
    },
    // API for the internal, pre-admitted device flow only; not a route or
    // a public substitute for consumeOwnerInvitation.
    async issueFromPasskey(proof,signal){
      if(passkeyAuthority===undefined)return null;
      signal?.throwIfAborted();
      const a=await passkeyAuthority.consumeProof(proof,signal);
      signal?.throwIfAborted();
      if(a?.demo!==true||a.permission!=='SCOPE_VIEW')return null;
      return redirect({owner:a.owner,account:a.account,ownerEpoch:a.epoch,
        expires:Math.min(a.expiresUtcMs,now()+300000),challenge:a.appChallenge,
        state:randomBytes(32).toString('base64url')});
    },
    async authorizeCallback(_context,req,signal){
      signal?.throwIfAborted();
      try{
        if(req.method!=='GET'||typeof req.url!=='string'||req.url.length>7000)return null;
        const url=new URL(req.url);
        if(url.origin!==origin||url.username||url.password||url.hash||
           url.pathname!==callbackPath||url.searchParams.size!==2)return null;
        const states=url.searchParams.getAll('state'),codes=url.searchParams.getAll('code');
        if(states.length!==1||codes.length!==1||!bounded(states[0],opaque)||
           !bounded(codes[0],/^[!-~]{1,2048}$/))return null;
        const raw=req.headers.get('cookie')??'';
        if(raw.length>4096)return null;
        const cookies=raw.split(';').map(x=>x.trim()).filter(x=>x.startsWith(cookieName+'='));
        if(cookies.length!==1)return null;
        const [encoded,sig,...extra]=cookies[0].slice(cookieName.length+1).split('.');
        if(extra.length||!bounded(encoded,/^[A-Za-z0-9_-]{1,500}$/)||
           !bounded(sig,opaque)||!same(sig,mac(encoded)))return null;
        const binding=JSON.parse(Buffer.from(encoded,'base64url').toString('utf8'));
        if(!validBinding(binding)||!same(states[0],binding.state))return null;
        if(Object.hasOwn(binding,'ownerEpoch')){
          if(!passkeyAuthority||!await passkeyAuthority.revalidateBinding({epoch:binding.ownerEpoch,
              owner:binding.owner,account:binding.account},signal))return null;
          signal?.throwIfAborted();
          if(!validBinding(binding))return null;
        }
        const grant=Object.freeze({owner:binding.owner,account:binding.account,expires:binding.expires,
          appChallenge:binding.challenge,code:codes[0],scope:'accounts',redirectUri});
        issuedGrants.set(grant,Object.hasOwn(binding,'ownerEpoch')
          ?Object.freeze({epoch:binding.ownerEpoch,owner:binding.owner,account:binding.account})
          :null);
        return grant;
      }catch{return null;}
    },
    async revalidateGrant(grant,signal){
      signal?.throwIfAborted();
      if(!issuedGrants.has(grant))return false;
      const binding=issuedGrants.get(grant);
      if(binding===null)return true; // Branded legacy, invite-only grant.
      const live=grant.expires>now()&&
        (await passkeyAuthority.revalidateBinding(binding,signal))===true;
      signal?.throwIfAborted();
      return live&&grant.expires>now();
    },
  };
}

// Only mount after the deployment can authenticate the owner's invitation.
// Keep the earlier diagnostic callback separate from this grant path.
export function createOwnerDataCallbackResponse({enabled=false,flow,delivery}={}){
  if(typeof enabled!=='boolean'||enabled&&(typeof delivery?.onVerifiedCallback!=='function'||
     typeof flow?.clearCookie!=='string'))throw Error('owner_callback_response_config');
  return async req=>{
    const headers={'Cache-Control':'no-store','Referrer-Policy':'no-referrer',
      'X-Content-Type-Options':'nosniff','Content-Security-Policy':"default-src 'none'; frame-ancestors 'none'"};
    if(!enabled||req.method!=='GET'||req.url.length>7000||req.url.split('?')[0]!==redirectUri)
      return new Response(null,{status:404,headers});
    headers['Set-Cookie']=flow.clearCookie;
    try{
      const signal=AbortSignal.any([req.signal,AbortSignal.timeout(15000)]);
      const handoff=await delivery.onVerifiedCallback(undefined,req,signal);
      const target=new URL(handoff);
      if(target.origin!==origin||target.pathname!=='/tradelab-preview34/ctrader-return'||
         target.username||target.password||target.search||
         !/^#data_ticket=[A-Za-z0-9_-]{43}$/.test(target.hash))throw Error('invalid_app_return');
      signal.throwIfAborted();
      return new Response(null,{status:303,headers:{...headers,Location:target.href}});
    }catch{return new Response(null,{status:404,headers});}
  };
}
