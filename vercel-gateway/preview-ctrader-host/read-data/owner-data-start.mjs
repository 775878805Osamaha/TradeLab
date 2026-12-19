import {randomBytes} from 'node:crypto';
import {ownerDataJsonHeader,readOwnerDataBody} from './owner-data-http.mjs';

const origin='https://tradelab-ctrader-preview-ro.vercel.app';
const path='/auth/ctrader/preview34/data-start';
const targetOrigin='https://id.ctrader.com';
const targetPath='/my/settings/openapi/grantingaccess/';
const callback=origin+'/auth/ctrader/preview34/callback';
const opaque=/^[A-Za-z0-9_-]{43}$/;
const valid=v=>typeof v==='string'&&opaque.test(v);
const noStore={'Cache-Control':'no-store','Referrer-Policy':'no-referrer','X-Content-Type-Options':'nosniff',
  'X-Frame-Options':'DENY'};
const reject=()=>new Response(null,{status:404,headers:{...noStore,'Content-Security-Policy':"default-src 'none'; frame-ancestors 'none'"}});
const clientScript=`
const status=document.querySelector('#status'), submit=document.querySelector('button');
const fields=/^#invite=([A-Za-z0-9_-]{43})&challenge=([A-Za-z0-9_-]{43})$/.exec(location.hash);
history.replaceState(null,'',location.pathname);
if(fields){
  status.textContent='متابعة تفويض حساب cTrader التجريبي للقراءة فقط.';
  submit.disabled=false;
  submit.addEventListener('click',async()=>{
    submit.disabled=true;
    try{
      const response=await fetch(location.pathname,{method:'POST',credentials:'same-origin',
        redirect:'error',cache:'no-store',headers:{'Content-Type':'application/json'},
        body:JSON.stringify({invite:fields[1],challenge:fields[2]})});
      if(!response.ok)throw Error();
      const data=await response.json(),url=new URL(data.location);
      if(url.origin!=='https://id.ctrader.com'||url.pathname!=='/my/settings/openapi/grantingaccess/'||
         url.username||url.password||url.hash)throw Error();
      location.replace(url.href);
    }catch{status.textContent='لم تكتمل المتابعة. اطلب رابط تفويض جديدًا.';}
  },{once:true});
}
`;

export function createOwnerDataStart({enabled=false,issueOwnerRedirect}={}){
  if(typeof enabled!=='boolean'||enabled&&typeof issueOwnerRedirect!=='function')
    throw Error('owner_data_start_config');
  return async req=>{
    if(!enabled||req.url!==origin+path)return reject();
    if(req.method==='GET'){
      const nonce=randomBytes(18).toString('base64url');
      const html='<!doctype html><html dir="rtl" lang="ar"><meta charset="utf-8">'+
        '<meta name="viewport" content="width=device-width,initial-scale=1">'+
        '<title>TradeLab | cTrader</title><main><h1>تفويض المالك</h1>'+
        '<p id="status">افتح رابط المالك الصحيح للمتابعة.</p>'+
        '<button type="button" disabled>متابعة إلى cTrader</button></main>'+
        '<script nonce="'+nonce+'">'+clientScript+'</script></html>';
      return new Response(html,{headers:{...noStore,'Content-Type':'text/html; charset=utf-8',
        'Content-Security-Policy':"default-src 'none'; script-src 'nonce-"+nonce+
          "'; connect-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'"}});
    }
    if(req.method!=='POST'||req.headers.get('origin')!==origin||
       req.headers.get('sec-fetch-site')!=='same-origin'||req.headers.has('authorization')||
       !ownerDataJsonHeader.test(req.headers.get('content-type')??''))return reject();
    const signal=AbortSignal.any([req.signal,AbortSignal.timeout(6500)]);
    try{
      const body=await readOwnerDataBody(req,signal);
      if(!body||Object.keys(body).length!==2||!valid(body.invite)||!valid(body.challenge))return reject();
      const flow=await issueOwnerRedirect(undefined,body,signal);
      const url=new URL(flow?.location);
      const params=url.searchParams;
      if(url.origin!==targetOrigin||url.pathname!==targetPath||url.username||url.password||url.hash||
         params.size!==5||params.get('redirect_uri')!==callback||params.get('scope')!=='accounts'||
         params.get('product')!=='web'||!valid(params.get('state'))||
         !/^46509_[A-Za-z0-9_-]{1,120}$/.test(params.get('client_id')??'')||
         typeof flow.setCookie!=='string'||!/^__Host-tl-ct-owner-data=[A-Za-z0-9_.-]+; Max-Age=[1-9][0-9]{0,2}; Path=\/; Secure; HttpOnly; SameSite=Lax$/.test(flow.setCookie))return reject();
      signal.throwIfAborted();
      return Response.json({location:url.href},{headers:{...noStore,'Set-Cookie':flow.setCookie}});
    }catch{return reject();}
  };
}
