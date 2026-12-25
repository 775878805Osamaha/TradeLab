// Browser-side owner connection; no credentials or provider tokens in the page.
const origin='https://tradelab-ctrader-preview-ro.vercel.app';
const path='/auth/ctrader/preview34/owner-connect';
const callback=origin+'/auth/ctrader/preview34/callback';
const provider='https://id.ctrader.com/my/settings/openapi/grantingaccess/';
const tokenRE=/^[A-Za-z0-9_-]{42}[AEIMQUYcgkosw048]$/;
const fragmentRE=/^#challenge=([A-Za-z0-9_-]{42}[AEIMQUYcgkosw048])$/;
const failure=Object.freeze({status:'unavailable'});
const rpID=new URL(origin).hostname;
const record=value=>value!==null&&typeof value==='object'&&!Array.isArray(value);

function officialRedirect(value,clientId){
  if(!record(value)||Object.keys(value).length!==1||
    typeof value.location!=='string'||value.location.length>2048)return null;
  const url=new URL(value.location),q=url.searchParams;
  if(url.origin+url.pathname!==provider||url.username||url.password||url.hash||
    q.size!==5||q.get('client_id')!==clientId||q.get('scope')!=='accounts'||
    q.get('product')!=='web'||q.get('redirect_uri')!==callback||
    !tokenRE.test(q.get('state')??''))return null;
  return url.href;
}

export function createOwnerConnectBrowser(
  {location,history,navigator,PublicKeyCredential,fetcher,allowed,clientId,resumeOnly=false}={},
){
  let challenge;
  try{
    const url=new URL(location.href);
    if(url.origin!==origin||url.pathname!==path||url.search||url.username||url.password)
      return null;
    const fragment=url.hash;
    history.replaceState(null,'',path);
    if(new URL(location.href).href!==origin+path)return null;
    challenge=fragmentRE.exec(fragment)?.[1];
  }catch{return null;}
  if(!challenge||typeof clientId!=='string'||!/^46509_[A-Za-z0-9_-]{1,120}$/.test(clientId)||
    typeof allowed!=='function'||typeof fetcher!=='function'||
    typeof PublicKeyCredential?.parseRequestOptionsFromJSON!=='function'||
    typeof navigator?.credentials?.get!=='function')return null;

  let generation=0,active,finished=false;
  function cancel(){
    generation++;
    active?.abort();
    active=null;
  }
  async function permit(stamp,signal){
    signal.throwIfAborted();
    return await allowed(signal)===true&&stamp===generation&&!signal.aborted&&!finished;
  }
  async function send(suffix,payload,signal){
    const res=await fetcher(path+suffix,{
      method:'POST',credentials:'same-origin',redirect:'error',cache:'no-store',
      referrerPolicy:'no-referrer',signal,
      headers:{'Content-Type':'application/json','Accept':'application/json'},
      body:JSON.stringify(payload),
    });
    if(!res.ok||res.redirected||res.url&&res.url!==origin+path+suffix||
      !/^application\/json(?:;\s*charset=utf-8)?$/i.test(res.headers.get('content-type')??''))
      return null;
    const limit=4096,declared=res.headers.get('content-length');
    if(declared!==null&&(!/^[1-9][0-9]{0,3}$/.test(declared)||Number(declared)>limit))
      return null;
    const reader=res.body?.getReader();
    if(!reader)return null;
    const bytes=new Uint8Array(limit);
    let used=0;
    const discard=()=>{void reader.cancel().catch(()=>{});};
    signal.addEventListener('abort',discard,{once:true});
    try{
      for(;;){
        signal.throwIfAborted();
        const {done,value}=await reader.read();
        signal.throwIfAborted();
        if(done)break;
        if(value.length>limit-used)return null;
        bytes.set(value,used);
        used+=value.length;
      }
      if(declared!==null&&Number(declared)!==used)return null;
      return JSON.parse(new TextDecoder('utf-8',{fatal:true}).decode(bytes.subarray(0,used)));
    }finally{
      signal.removeEventListener('abort',discard);
      discard();
    }
  }

  return Object.freeze({cancel,async run(){
    if(active||finished)return failure;
    const stamp=++generation,controller=new AbortController();
    active=controller;
    const signal=AbortSignal.any([controller.signal,AbortSignal.timeout(120000)]);
    try{
      if(!await permit(stamp,signal))return failure;
      const options=await send('/options',{challenge},signal);
      if(!record(options)||options.rpId!==rpID||options.userVerification!=='required'||
        typeof options.challenge!=='string'||!tokenRE.test(options.challenge)||
        !Array.isArray(options.allowCredentials)||options.allowCredentials.length!==0||
        !await permit(stamp,signal))return failure;
      const publicKey=PublicKeyCredential.parseRequestOptionsFromJSON(options);
      const credential=await navigator.credentials.get({publicKey,signal});
      if(typeof credential?.toJSON!=='function'||!await permit(stamp,signal))return failure;
      const response=credential.toJSON();
      if(!record(response)||response.type!=='public-key'||typeof response.id!=='string'||
        response.id!==response.rawId||JSON.stringify(response).length>15000)return failure;
      const verified=await send('/verify',{challenge,response},signal);
      if(!verified||!await permit(stamp,signal))return failure;
      let url;
      if(resumeOnly===true){
        const prefix=origin+'/tradelab-preview34/ctrader-return#data_ticket=';
        if(!record(verified)||Object.keys(verified).length!==1||
           typeof verified.location!=='string'||!verified.location.startsWith(prefix)||
           !tokenRE.test(verified.location.slice(prefix.length)))return failure;
        url=verified.location;
      }else url=officialRedirect(verified,clientId);
      if(!url)return failure;
      finished=true;
      return {status:'verified',location:url};
    }catch{return failure;}
    finally{if(active===controller)active=null;}
  }});
}
