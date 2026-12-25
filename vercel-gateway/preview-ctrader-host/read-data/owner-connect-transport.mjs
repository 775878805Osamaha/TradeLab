// Exact-origin owner-connect transport. Requires independent, protected
// browser admission and an operator-qualified rollout before serving requests.
import {ownerPasskeyOrigin as origin,ownerPasskeyRpId as rpID}
  from './owner-passkey-proof.mjs';

const path=origin+'/auth/ctrader/preview34/owner-connect';
const provider='https://id.ctrader.com/my/settings/openapi/grantingaccess/';
const callback=origin+'/auth/ctrader/preview34/callback';
const cookie='__Host-tl-ct-owner-passkey';
const common={'Cache-Control':'no-store','Referrer-Policy':'no-referrer',
  'X-Content-Type-Options':'nosniff','Content-Security-Policy':"default-src 'none'; frame-ancestors 'none'"};
const suffix='; Path=/; Secure; HttpOnly; SameSite=Strict';
const clear=cookie+'=; Max-Age=0'+suffix;
const reject=()=>new Response(null,{status:404,headers:common});
const good=value=>typeof value==='string'&&/^[A-Za-z0-9_-]{43}$/.test(value)&&
  Buffer.from(value,'base64url').toString('base64url')===value;

function readCookie(req){
  const raw=req.headers.get('cookie')??'';
  if(raw.length>2048)return null;
  const matches=raw.split(';').map(x=>x.trim()).filter(x=>x.startsWith(cookie+'='));
  const value=matches.length===1?matches[0].slice(cookie.length+1):null;
  return good(value)?value:null;
}

async function bodyJson(req,cap,signal){
  const len=req.headers.get('content-length');
  if(!req.body||len!==null&&(!/^[1-9][0-9]{0,4}$/.test(len)||Number(len)>cap))
    throw Error('owner_connect_body');
  signal.throwIfAborted();
  const reader=req.body.getReader();
  const cancel=()=>{void reader.cancel().catch(()=>{});};
  signal.addEventListener('abort',cancel,{once:true});
  const bytes=new Uint8Array(cap);
  let used=0;
  try{
    while(true){
      signal.throwIfAborted();
      const {value,done}=await reader.read();
      signal.throwIfAborted();
      if(done)break;
      if(value.length>cap-used)throw Error('owner_connect_body');
      bytes.set(value,used);used+=value.length;
    }
    if(len!==null&&used!==Number(len))throw Error('owner_connect_body');
    return JSON.parse(new TextDecoder('utf-8',{fatal:true}).decode(bytes.subarray(0,used)));
  }finally{
    signal.removeEventListener('abort',cancel);
    cancel();
  }
}

function providerLocation(out,clientId){
  const url=new URL(out?.location),p=url.searchParams;
  if(url.origin+url.pathname!==provider||url.username||url.password||url.hash||p.size!==5||
    p.getAll('state').length!==1||!good(p.get('state'))||p.get('scope')!=='accounts'||
    p.get('redirect_uri')!==callback||p.get('product')!=='web'||p.get('client_id')!==clientId||
    typeof out.setCookie!=='string'||!/^__Host-tl-ct-owner-data=[A-Za-z0-9_.-]+; Max-Age=[1-9][0-9]{0,2}; Path=\/; Secure; HttpOnly; SameSite=Lax$/.test(out.setCookie))
    return null;
  return url.href;
}

export function createOwnerConnectTransport({proof,flow,clientId,isQualified,authorizeBrowser,resumeOnly=false,now=Date.now}={}){
  if(typeof clientId!=='string'||!/^46509_[A-Za-z0-9_-]{1,120}$/.test(clientId)||
    typeof isQualified!=='function'||typeof authorizeBrowser!=='function'||
    typeof proof?.discardUnpublishedChallenge!=='function'||typeof proof?.ownerAvailable!=='function'||typeof proof?.begin!=='function'||typeof proof?.finish!=='function'||typeof flow?.issueFromPasskey!=='function')
    throw Error('owner_connect_transport_config');
  return async req=>{
    if(!(req instanceof Request))return reject();
    const signal=AbortSignal.any([req.signal,AbortSignal.timeout(6500)]);
    try{
      if(req.url===path+'/readiness'&&req.method==='GET'){
        if(req.headers.has('authorization')||await isQualified(signal)!==true||
          await proof.ownerAvailable(signal)!==true)return reject();
        signal.throwIfAborted();
        return Response.json({enabled:true,protocol:'tradelab.ctrader.owner-connect.v1',scope:'accounts',
          ownerVerification:'passkey_uv_required',demoOnly:true},{headers:common});
      }
      const phase=req.url===path+'/options'?'begin':req.url===path+'/verify'?'finish':null;
      if(!phase||req.method!=='POST'||req.headers.get('origin')!==origin||
        req.headers.get('sec-fetch-site')!=='same-origin'||req.headers.has('authorization')||
        !/^application\/json(?:; charset=utf-8)?$/i.test(req.headers.get('content-type')??''))
        return reject();
      const body=await bodyJson(req,phase==='begin'?256:16384,signal);
      if(!body||Array.isArray(body)||Object.keys(body).length!==(phase==='begin'?1:2)||
        !good(body.challenge)||(phase==='finish'&&
          (!body.response||typeof body.response!=='object'||Array.isArray(body.response))))return reject();
      const token=phase==='finish'?readCookie(req):null;
      if(phase==='finish'&&!token)return reject();
      // The host must provide independently authenticated browser admission.
      // Origin/Fetch Metadata alone does not authorize this operation.
      const admit=async()=>await isQualified(signal)===true&&
        await authorizeBrowser(req,{phase,appChallenge:body.challenge,signal})===true;
      if(!await admit())return reject();
      signal.throwIfAborted();
      if(phase==='begin'){
        const started=await proof.begin(body.challenge,signal);
        signal.throwIfAborted();
        if(!good(started?.browser)||!good(started?.options?.challenge)||
          started.options.rpId!==rpID||started.options.userVerification!=='required'||
          !Array.isArray(started.options.allowCredentials)||started.options.allowCredentials.length!==0)return reject();
        if(!await admit()){
          await proof.discardUnpublishedChallenge(started.browser,signal);
          return reject();
        }
        signal.throwIfAborted();
        return Response.json(started.options,{headers:{...common,'Set-Cookie':
          cookie+'='+started.browser+'; Max-Age=120'+suffix}});
      }
      const verified=await proof.finish(token,body.response,signal);
      signal.throwIfAborted();
      if(!verified||verified.appChallenge!==body.challenge||verified.demo!==true||
        verified.permission!=='SCOPE_VIEW'||!await admit())return reject();
      signal.throwIfAborted();
      const out=await flow.issueFromPasskey(verified,signal);
      signal.throwIfAborted();
      if(resumeOnly===true){
        const prefix=origin+'/tradelab-preview34/ctrader-return#data_ticket=';
        if(typeof out?.location!=='string'||!out.location.startsWith(prefix)||
           !good(out.location.slice(prefix.length))||!Number.isSafeInteger(out.notAfter)||
           !await admit()||out.notAfter<=now())return reject();
        signal.throwIfAborted();
        return Response.json({location:out.location},{headers:{...common,'Set-Cookie':clear}});
      }
      const location=providerLocation(out,clientId);
      // Issuing may await durable proof consumption. Do not deliver its
      // result if browser admission was withdrawn during that wait.
      if(!location||!await admit())return reject();
      signal.throwIfAborted();
      const headers=new Headers(common);
      headers.append('Set-Cookie',clear);headers.append('Set-Cookie',out.setCookie);
      return Response.json({location},{headers});
    }catch{return reject();}
  };
}
