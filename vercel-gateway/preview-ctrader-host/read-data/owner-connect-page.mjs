// Candidate browser entry for the exact registered host. This module is not
// in the deployed route inventory. An authenticated browser admission port
// must be supplied by the hosting operator, never by the browser itself.
import {randomBytes} from 'node:crypto';
import {readFileSync} from 'node:fs';
import {createOwnerConnectTransport} from './owner-connect-transport.mjs';
import {ownerPasskeyOrigin as origin} from './owner-passkey-proof.mjs';

const path=origin+'/auth/ctrader/preview34/owner-connect';
const baseHeaders={'Cache-Control':'no-store','Referrer-Policy':'no-referrer',
  'X-Content-Type-Options':'nosniff','X-Frame-Options':'DENY'};
const reject=()=>new Response(null,{status:404,headers:baseHeaders});
const source=readFileSync(new URL('./owner-connect-browser.mjs',import.meta.url),'utf8')
  .replace('export function createOwnerConnectBrowser','function createOwnerConnectBrowser');

export function createProtectedOwnerConnect({
    clientId,flow,proof,isQualified,authorizeBrowser,resumeOnly=false,now=Date.now,
}={}){
  // Never treat a record identifier or fixture client ID as deployed OAuth credentials.
  if(typeof clientId!=='string'||!/^46509_[A-Za-z0-9_-]{1,120}$/.test(clientId)||
    clientId==='46509_fixture'||typeof isQualified!=='function'||
    typeof authorizeBrowser!=='function')throw Error('owner_connect_not_qualified');
  const transport=createOwnerConnectTransport({clientId,flow,proof,isQualified,authorizeBrowser,resumeOnly,now});
  return Object.freeze({flow, async handle(req){
    if(!(req instanceof Request))return reject();
    if(req.url!==path)return transport(req);
    if(req.method!=='GET'||req.headers.has('authorization'))return reject();
    const signal=AbortSignal.any([req.signal,AbortSignal.timeout(6500)]);
    try{
      if(await isQualified(signal)!==true||
        await authorizeBrowser(req,{phase:'page',signal})!==true||
        await proof.ownerAvailable(signal)!==true)return reject();
      signal.throwIfAborted();
      const nonce=randomBytes(18).toString('base64');
      // The only interpolated config is the strictly constrained public ID.
      // The form collects a device passkey assertion, never a cTrader login.
      return new Response(`<!doctype html><html lang="ar" dir="rtl"><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1"><title>TradeLab · cTrader</title>
<main><h1>ربط cTrader</h1><p>${resumeOnly?'تحقق بمفتاح المرور للعودة إلى حسابك التجريبي بصلاحية القراءة فقط. لن يُطلب تفويض جديد.':'تحقق من ملكية TradeLab بمفتاح المرور، ثم أكمل التفويض على موقع cTrader الرسمي. الحساب التجريبي للقراءة فقط.'}</p>
<button id="continue" type="button" disabled>${resumeOnly?'تحقق وعُد إلى TradeLab':'تحقق وتابع إلى cTrader'}</button>
<p id="status" role="status"></p></main>
<script nonce="${nonce}">${source}
const button=document.getElementById('continue'), status=document.getElementById('status');
const flow=createOwnerConnectBrowser({location,history,navigator,
  PublicKeyCredential:globalThis.PublicKeyCredential,fetcher:fetch.bind(globalThis),
  clientId:${JSON.stringify(clientId)},resumeOnly:${resumeOnly===true},allowed:()=>document.visibilityState==='visible'});
if(!flow){status.textContent='تعذر بدء التحقق. افتح الربط مجددًا من TradeLab في متصفح يدعم مفاتيح المرور.';}
else{
  button.disabled=false;
  addEventListener('pagehide',flow.cancel,{once:true});
  button.addEventListener('click',async()=>{
    button.disabled=true;status.textContent='جارٍ التحقق…';
    const result=await flow.run();
    if(result.status==='verified'){location.assign(result.location);return;}
    status.textContent='لم يكتمل التحقق. يمكنك المحاولة مجددًا.';button.disabled=false;
  });
}
</script></html>`,{headers:{...baseHeaders,'Content-Type':'text/html; charset=utf-8',
        'Content-Security-Policy':`default-src 'none'; script-src 'nonce-${nonce}'; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'`,
        'Permissions-Policy':'publickey-credentials-get=(self)'}});
    }catch{return reject();}
  }});
}
