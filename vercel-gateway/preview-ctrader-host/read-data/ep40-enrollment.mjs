// Private Preview source. An independently authenticated owner session and
// an existing first-enrollment reservation are mandatory. This adapter cannot
// create either one, arm custody, select an account or initiate OAuth.
import {createHash,randomBytes} from 'node:crypto';
import {readFileSync} from 'node:fs';

const origin='https://tradelab-ctrader-preview-ro.vercel.app';
const page=origin+'/auth/ctrader/ep40/enroll';
const steps=['begin','register','prove'];
const registration=origin+'/auth/ctrader/preview34/private-registration/';
const opaque=x=>typeof x==='string'&&/^[\w-]{43}$/.test(x)&&Buffer.from(x,'base64url').toString('base64url')===x;
const digest=s=>createHash('sha256').update(s,'ascii').digest('base64url');
const check=yes=>{if(!yes)throw Error('enrollment_unavailable');};
const headers={'Cache-Control':'no-store','Referrer-Policy':'no-referrer','X-Content-Type-Options':'nosniff',
  'X-Frame-Options':'DENY','Cross-Origin-Opener-Policy':'same-origin','Cross-Origin-Resource-Policy':'same-origin',
  'Permissions-Policy':'publickey-credentials-create=(self), publickey-credentials-get=(self)'};
const denied=()=>new Response(null,{status:404,headers});

export function ep40EnrollmentRoute(url){
  return url===page||steps.some(step=>url===page+'/'+step);
}

// This function runs in an isolated browser module, beside the existing
// enrollmentUI. Neither the fragment nor the WebAuthn IDs enter HTML or logs.
function enrollmentPage(){
  let fragment=location.hash;
  history.replaceState(null,'',location.pathname);
  const action=document.getElementById('action'),status=document.getElementById('status');
  const ar=document.documentElement.lang==='ar';
  const message=(arabic,english)=>{status.textContent=ar?arabic:english;};
  const stop=()=>{
    fragment='';
    action.disabled=true;
    message('لم يتأكد التسجيل. عُد إلى التطبيق للتحقق من الحالة.',
      'Enrollment is unconfirmed. Return to the app to check its status.');
  };
  if(!/^#handle=[\w-]{43}$/.test(fragment)||window.top!==window||!isSecureContext)return stop();
  const controller=new AbortController();
  window.addEventListener('pagehide',()=>{controller.abort();stop();},{once:true});
  async function send(step,body={}){
    const response=await fetch(location.pathname+'/'+step,{method:'POST',mode:'same-origin',
      credentials:'same-origin',cache:'no-store',redirect:'error',referrerPolicy:'no-referrer',
      signal:AbortSignal.any([controller.signal,AbortSignal.timeout(12000)]),
      headers:{'Content-Type':'application/json'},body:JSON.stringify({pair:fragment.slice(8),body})});
    if(response.status!==200||response.headers.get('content-type')?.split(';')[0]!=='application/json')
      throw Error('unavailable');
    return response.json();
  }
  const ui=enrollmentUI({begin:()=>send('begin'),register:b=>send('register',b),prove:b=>send('prove',b)});
  let proof=false;
  action.addEventListener('click',async event=>{
    if(!event.isTrusted||action.disabled||!fragment)return;
    action.disabled=true;
    try{
      const state=await (proof?ui.prove():ui.create());
      if(controller.signal.aborted)return;
      if(!proof&&state==='proof_required'){
        proof=true;
        message('أكّد ملكية مفتاح المرور الذي أنشأته.','Confirm the passkey you just created.');
        action.textContent=ar?'تأكيد مفتاح المرور':'Confirm passkey';
        action.disabled=false;
      }else if(proof&&state==='verified'){
        fragment='';
        message('تم التحقق من مفتاح المرور. عُد إلى التطبيق لإكمال الربط.',
          'Passkey verified. Return to the app to finish pairing.');
      }else stop();
    }catch{stop();}
  });
  action.disabled=false;
}

function documentResponse(ar){
  const nonce=randomBytes(24).toString('base64');
  const csp="default-src 'none'; script-src 'nonce-"+nonce+"'; style-src 'nonce-"+nonce+
    "'; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'";
  const ui=readFileSync(new URL('../../scripts/private-registration/enroll-browser.mjs',import.meta.url),'utf8');
  const script=ui+'\n('+enrollmentPage.toString()+')();';
  check(!/<\/script/i.test(script));
  const title=ar?'تسجيل مفتاح المرور':'Register a passkey';
  return new Response(`<!doctype html><html lang="${ar?'ar':'en'}" dir="${ar?'rtl':'ltr'}">
<meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>TradeLab · ${title}</title>
<style nonce="${nonce}">body{margin:0;color:#122a43;background:#f4f7fb;font:1rem/1.7 system-ui,sans-serif}
main{max-width:28rem;margin:8vh auto;padding:1.5rem}h1{font-size:1.65rem;line-height:1.35}
button{border:0;background:#123f90;color:white;font:inherit;font-weight:bold;padding:.8rem 1rem;
width:100%;border-radius:.7rem}button:disabled{opacity:.5}p{min-height:4rem}</style>
<main><b dir="ltr">TradeLab</b><h1>${title}</h1>
<p role="status" id="status">${ar?'تأكّد أن طلب الربط صدر من تطبيقك على هذا الهاتف. سيبقى الحساب التجريبي للقراءة فقط.':
  'Continue only if you started pairing in the app on this phone. Demo access stays read-only.'}</p>
<button id="action" type="button" disabled>${ar?'إنشاء مفتاح مرور':'Create passkey'}</button></main>
<script type="module" nonce="${nonce}">${script}</script></html>`,
    {headers:{...headers,'Content-Type':'text/html; charset=utf-8','Content-Security-Policy':csp}});
}

async function payload(request,signal){
  let size=0;
  const chunks=[];
  for await(const part of request.body){
    signal.throwIfAborted();
    size+=part.byteLength;
    check(size<=16500);
    chunks.push(part);
  }
  const data=JSON.parse(new TextDecoder('utf-8',{fatal:true}).decode(Buffer.concat(chunks)));
  check(opaque(data?.pair)&&Object.keys(data).length===2&&data.body&&typeof data.body==='object'&&
    !Array.isArray(data.body));
  return data;
}

// resolveOwner gets only existing private session metadata, never the
// submitted handle or credential. Its ports authenticate independent pins.
// The identity stages and the final atomic install use the existing registrar.
export function createEp40Enrollment({enabled=false,device,resolveOwner,now=Date.now}={}){
  if(enabled===false)return async()=>denied();
  check(enabled===true&&typeof device?.registration==='function'&&typeof resolveOwner==='function');
  return async request=>{
    try{
      const h=request.headers,get=request.url===page;
      check(ep40EnrollmentRoute(request.url)&&!h.has('authorization')&&!h.has('content-encoding')&&
        h.get('cookie')&&h.get('cookie').length<=4096);
      if(get)check(request.method==='GET'&&!h.has('origin')&&h.get('sec-fetch-dest')==='document'&&
        h.get('sec-fetch-mode')==='navigate'&&['none','same-origin'].includes(h.get('sec-fetch-site')));
      else check(request.method==='POST'&&h.get('origin')===origin&&h.get('sec-fetch-site')==='same-origin'&&
        h.get('content-type')==='application/json'&&Number(h.get('content-length'))<=16500);
      const signal=AbortSignal.any([request.signal,AbortSignal.timeout(10000)]);
      signal.throwIfAborted();
      const metadata=new Request(request.url,{method:request.method,headers:{cookie:h.get('cookie')},signal});
      const ports=await resolveOwner(metadata,signal);
      check(opaque(ports?.sessionId)&&typeof ports.stageCommand==='function'&&
        typeof ports.acceptBegin==='function'&&typeof ports.authenticate==='function');
      const authority=ports.authority;
      check(authority?.demo===true&&authority.permission==='SCOPE_VIEW'&&opaque(authority.installation)&&
        opaque(authority.authorizationEpoch)&&/^[a-f0-9]{40}$/.test(authority.release)&&
        Number.isSafeInteger(authority.account)&&authority.account>0&&
        typeof authority.owner==='string'&&/^[\w-]{1,100}$/.test(authority.owner));
      const matches=row=>['installation','owner','account','release','authorizationEpoch','demo','permission']
        .every(k=>row?.[k]===authority[k]);
      const fresh=x=>Number.isSafeInteger(x)&&x>now()&&x-now()<=120000;
      async function authenticate(){
        signal.throwIfAborted();
        const a=await ports.authenticate(metadata,signal);
        check(matches(a)&&a.operator&&a.intent==='first_enrollment'&&a.ownerVerified===true&&
          a.installationVerified===true&&a.demoVerified===true&&a.inventoryVerified===true&&
          a.sessionId===ports.sessionId&&opaque(a.leaseVersion)&&opaque(a.appChallenge)&&
          opaque(a.pairDigest)&&fresh(a.expires));
        const slot=await ports.custody.registrationReservation(a.operator,signal);
        signal.throwIfAborted();
        check(matches(slot)&&slot.state==='initial_reserved'&&slot.browserDigest===digest(ports.sessionId)&&
          fresh(slot.expires)&&fresh(a.expires));
        return {...a,expires:Math.min(slot.expires,a.expires)};
      }
      if(get){
        await authenticate();
        return documentResponse(/^ar(?:[-,;]|$)/i.test(h.get('accept-language')??'ar'));
      }
      const {pair,body}=await payload(request,signal);
      const first=await authenticate();
      check(first.pairDigest===digest(pair));
      const handler=await device.registration(pair,{...ports,async authenticate(){
        const a=await authenticate();
        check(a.pairDigest===first.pairDigest&&a.appChallenge===first.appChallenge&&
          a.leaseVersion===first.leaseVersion&&fresh(first.expires));
        return {...a,expires:Math.min(first.expires,a.expires)};
      }},signal);
      const step=request.url.slice(page.length+1);
      const result=await handler(new Request(registration+step,{method:'POST',signal,
        headers:{origin,'sec-fetch-site':'same-origin','content-type':'application/json'},
        body:JSON.stringify(body)}));
      signal.throwIfAborted();
      check(result.status===200&&fresh(first.expires));
      const data=await result.json();
      check(step==='prove'?data===true:opaque(data?.handle)&&data.options&&Object.keys(data).length===2);
      return Response.json(data,{headers});
    }catch{return denied();}
  };
}
