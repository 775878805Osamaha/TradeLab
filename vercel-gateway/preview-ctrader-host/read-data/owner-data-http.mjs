import {validBrokerLabel} from './read-market.mjs';
// App-side exchange only. Owner invitation and provider callback admission
// are deliberately separate; this endpoint never receives an OAuth code.
const origin='https://tradelab-ctrader-preview-ro.vercel.app';
const path='/auth/ctrader/preview34/data-redeem';
const token=/^[A-Za-z0-9_-]{43}$/;
const credentialPattern=/^[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$/;
const reject=()=>new Response(null,{status:404,headers:{'Cache-Control':'no-store'}});
export const ownerDataJsonHeader=/^application\/json(?:; charset=utf-8)?$/i;

export async function readOwnerDataBody(req,signal){
  const expected=req.headers.get('content-length');
  if(expected!==null&&(!/^[1-9][0-9]{0,2}$/.test(expected)||Number(expected)>256))
    throw Error('invalid body');
  if(!req.body)throw Error('empty body');
  const reader=req.body.getReader();
  const abort=()=>{void reader.cancel().catch(()=>{});};
  signal.addEventListener('abort',abort,{once:true});
  try{
    const buf=new Uint8Array(256);
    let end=0;
    for(;;){
      signal.throwIfAborted();
      const {done,value}=await reader.read();
      signal.throwIfAborted();
      if(done)break;
      if(end+value.length>buf.length)throw Error('oversize body');
      buf.set(value,end);end+=value.length;
    }
    if(expected!==null&&end!==Number(expected))throw Error('short body');
    return JSON.parse(new TextDecoder('utf-8',{fatal:true}).decode(buf.subarray(0,end)));
  }finally{
    signal.removeEventListener('abort',abort);
    abort();
  }
}

export function createOwnerDataRedeem({enabled=false,delivery,authorizeSession,now=Date.now}={}){
  if(typeof enabled!=='boolean'||enabled&&
    (typeof delivery?.redeem!=='function'||typeof authorizeSession!=='function'))
    throw Error('owner_data_redeem_config');
  return async req=>{
    const allowed=req.headers.get('origin');
    if(!enabled||req.url!==origin+path||req.method!=='POST'||
       (allowed!==null&&allowed!==origin)||req.headers.has('authorization')||
       req.headers.has('cookie')||!ownerDataJsonHeader.test(req.headers.get('content-type')??''))
      return reject();
    const signal=AbortSignal.any([req.signal,AbortSignal.timeout(6500)]);
    try{
      const parsed=await readOwnerDataBody(req,signal);
      if(!parsed||Object.keys(parsed).length!==2||typeof parsed.ticket!=='string'||
         !token.test(parsed.ticket)||typeof parsed.verifier!=='string'||
         !/^[A-Za-z0-9._~-]{43,128}$/.test(parsed.verifier))return reject();
      const out=await delivery.redeem(parsed,signal);
      if(typeof out?.credential!=='string'||out.credential.length>180||
         !credentialPattern.test(out.credential)||!Number.isSafeInteger(out.expiresUtcMs)||
         out.expiresUtcMs<=now())return reject();
      const authority=await authorizeSession(out.credential,signal);
      if(!Number.isSafeInteger(authority?.account)||authority.account<1||
         authority.expires!==out.expiresUtcMs)return reject();
      signal.throwIfAborted();
      if(out.expiresUtcMs<=now())return reject();
      return Response.json({sessionToken:out.credential,permission:'read_only',
        expiresUtcMs:out.expiresUtcMs,accountId:String(authority.account)},{
        headers:{'Cache-Control':'no-store','X-Content-Type-Options':'nosniff','Referrer-Policy':'no-referrer'},
      });
    }catch{return reject();}
  };
}

// No caller-selectable account and no provider credentials in either direction.
export function createOwnerDataSymbols({enabled=false,readSymbols}={}){
  if(typeof enabled!=='boolean'||enabled&&typeof readSymbols!=='function')
    throw Error('owner_data_symbols_config');
  return async req=>{
    const givenOrigin=req.headers.get('origin');
    const auth=req.headers.get('authorization')??'';
    const credential=auth.startsWith('Bearer ')?auth.slice(7):'';
    const base=origin+'/v1/owner-read/symbols';
    const taxonomy=req.url===base+'?taxonomy=1';
    if(!enabled||(req.url!==base&&!taxonomy)||req.method!=='GET'||
       (givenOrigin!==null&&givenOrigin!==origin)||req.headers.has('cookie')||
       credential.length>180||!credentialPattern.test(credential))return reject();
    const signal=AbortSignal.any([req.signal,AbortSignal.timeout(6500)]);
    try{
      const rows=await readSymbols(credential,signal,taxonomy);
      signal.throwIfAborted();
      if(!Array.isArray(rows)||!rows.length||rows.length>20000)return reject();
      const ids=new Set(),names=new Set(),symbols=[];
      for(const r of rows){
        if(!Number.isSafeInteger(r?.id)||r.id<1||typeof r.name!=='string'||
           r.name.length<1||r.name.length>140||r.name.trim()!==r.name||
           /[\u0000-\u001F\u007F]/u.test(r.name)||ids.has(r.id)||names.has(r.name))return reject();
        ids.add(r.id);names.add(r.name);
        const row={id:r.id,name:r.name};
        if(taxonomy&&validBrokerLabel(r.category)){
          row.category=r.category;
          if(validBrokerLabel(r.assetClass))row.assetClass=r.assetClass;
        }
        symbols.push(row);
      }
      let body=JSON.stringify({symbols});
      if(taxonomy&&Buffer.byteLength(body)>1024*1024)
        body=JSON.stringify({symbols:symbols.map(({id,name})=>({id,name}))});
      if(Buffer.byteLength(body)>1024*1024)return reject();
      return new Response(body,{headers:{'Content-Type':'application/json;charset=utf-8',
        'Cache-Control':'no-store','X-Content-Type-Options':'nosniff','Referrer-Policy':'no-referrer'}});
    }catch{return reject();}
  };
}

// This is self-service for an already paired mobile credential, never an
// operator endpoint. There is no caller-supplied owner, lease or account.
export function createOwnerMobileSessionHttp({active,revoke,snapshot,now=Date.now}){
  if(typeof active!=='function'||typeof revoke!=='function'||typeof snapshot!=='function')
    throw Error('owner_mobile_session_config');
  const base=origin+'/v1/owner-read/session';
  const noStore={'Cache-Control':'no-store','X-Content-Type-Options':'nosniff','Referrer-Policy':'no-referrer'};
  async function handle(req,retiring){
    const requestOrigin=req.headers.get('origin'), auth=req.headers.get('authorization')??'';
    const credential=auth.startsWith('Bearer ')?auth.slice(7):'';
    if(req.url!==(retiring?base+'/revoke':base)||req.method!==(retiring?'POST':'GET')||
       (requestOrigin!==null&&requestOrigin!==origin)||req.headers.has('cookie')||
       credential.length>180||!credentialPattern.test(credential)||
       (retiring&&!ownerDataJsonHeader.test(req.headers.get('content-type')??'')))return reject();
    const signal=AbortSignal.any([req.signal,AbortSignal.timeout(8000)]);
    try{
      if(retiring){
        const body=await readOwnerDataBody(req,signal);
        if(!body||Array.isArray(body)||typeof body!=='object'||Object.keys(body).length!==0)
          return reject();
        const retired=await revoke(credential,signal);
        if(retired!==true)return reject();
        signal.throwIfAborted();
        return new Response(null,{status:204,headers:noStore});
      }
      const info=await active(credential,signal);
      signal.throwIfAborted();
      if(info?.scope!=='SCOPE_VIEW'||info.demo!==true||
         !Number.isSafeInteger(info.account)||info.account<1||
         !Number.isSafeInteger(info.expires)||info.expires<=now())return reject();
      return Response.json({accountId:String(info.account),expiresUtcMs:info.expires,
          permission:'read_only',demo:true},{headers:noStore});
    }catch{return reject();}
  }
  return {sessionRequest:req=>handle(req,false),sessionRevokeRequest:req=>handle(req,true),
    async snapshotRequest(req){
      const requestOrigin=req.headers.get('origin'),auth=req.headers.get('authorization')??'';
      const credential=auth.startsWith('Bearer ')?auth.slice(7):'';
      const url=new URL(req.url),symbol=Number(url.searchParams.get('symbol'));
      if(req.method!=='GET'||!Number.isSafeInteger(symbol)||symbol<1||
         req.url!==origin+'/v1/owner-read/snapshot?symbol='+symbol||
         (requestOrigin!==null&&requestOrigin!==origin)||req.headers.has('cookie')||
         credential.length>180||!credentialPattern.test(credential))return reject();
      const signal=AbortSignal.any([req.signal,AbortSignal.timeout(8500)]);
      try{
        const read=await snapshot(credential,symbol,signal),q=read?.quote;
        signal.throwIfAborted();
        const t=now(),oldest=read?.oldestSideUtcMs;
        if(!Number.isSafeInteger(oldest)||oldest<=t-2000||oldest>q?.timestamp||
           q?.provider!=='ctrader'||q.symbol!==symbol||!Number.isSafeInteger(q.timestamp)||
           q.timestamp>t||q.timestamp<=t-2000||
           ![q.bid,q.ask,q.spread].every(Number.isFinite)||
           q.bid<=0||q.ask<q.bid||q.spread<0||
           Math.abs(q.ask-q.bid-q.spread)>Math.abs(q.ask-q.bid)*1e-7+1e-10)
          return reject();
        const {timestamp,bid,ask,spread}=q;
        // One fresh sample; it establishes no continuity or candle history.
        return Response.json({type:'quote',symbol,timestamp,bid,ask,spread,
          gapUnverified:true,expiresUtcMs:oldest+2000},{headers:noStore});
      }catch{return reject();}
    }};
}
