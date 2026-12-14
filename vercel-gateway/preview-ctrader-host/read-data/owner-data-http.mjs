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
      if(!await authorizeSession(out.credential,signal))return reject();
      signal.throwIfAborted();
      if(out.expiresUtcMs<=now())return reject();
      return Response.json({sessionToken:out.credential,permission:'read_only',
        expiresUtcMs:out.expiresUtcMs},{
        headers:{'Cache-Control':'no-store','X-Content-Type-Options':'nosniff','Referrer-Policy':'no-referrer'},
      });
    }catch{return reject();}
  };
}
