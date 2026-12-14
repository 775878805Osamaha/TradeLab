import {randomBytes,createHash,createHmac,timingSafeEqual} from 'node:crypto';
import {redisClaimOnce,createStrictBrokerPorts} from '../services.mjs';
import {CTraderGateway} from '../../ctrader.mjs';
import {admissionDigest,preflightDigest,admissionEnds} from './owner-admission.mjs';

const host='tradelab-ctrader-preview-ro.vercel.app';
const origin='https://'+host;
const entry='/auth/ctrader/preview34/owner-check';
const callback=origin+'/auth/ctrader/preview34/callback';
const cookieName='__Host-tl-ct-owner-check';
const ns='tradelab.integratedpreview.ctrader.';
const valid=s=>typeof s==='string'&&/^[A-Za-z0-9_-]{43}$/.test(s);
const digest=s=>createHash('sha256').update(s).digest('base64url');
const equal=(a,b)=>valid(a)&&valid(b)&&timingSafeEqual(Buffer.from(a),Buffer.from(b));
const headers={'Cache-Control':'no-store','Referrer-Policy':'no-referrer','X-Frame-Options':'DENY',
  'X-Content-Type-Options':'nosniff','Content-Type':'text/plain; charset=utf-8',
  'Content-Security-Policy':"default-src 'none'; frame-ancestors 'none'; base-uri 'none'"};
const cookie=(s,age)=>cookieName+'='+s+'; Max-Age='+age+'; Path=/; Secure; HttpOnly; SameSite=Lax';
const pageJs=`const n=location.hash.slice(1); history.replaceState(null,'',location.pathname);
if(/^[A-Za-z0-9_-]{43}$/.test(n)){document.querySelector('input').value=n;
document.querySelector('button').disabled=false;}`;
const landing=`<!doctype html><html lang="ar" dir="rtl"><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>اختبار cTrader الخاص</title><h1>اختبار cTrader | قراءة فقط</h1>
<p>اختر حسابًا تجريبيًا فقط. الاختبار لا يحفظ رموز حسابك ولا ينفذ أوامر.</p>
<form method="post" action="${entry}"><input type="hidden" name="invite"><button disabled>فتح موقع cTrader الرسمي</button></form><script>${pageJs}</script></html>`;
export function makeOwnerCheck({config,claimOnce,exchange,now=Date.now,report=()=>{}}){
  return async (req,res,route)=>{
    function out(code,body='',extra={}){res.writeHead(code,{...headers,...extra});res.end(body);}
    function result(code,label){report(label);out(code,label,{'Set-Cookie':cookie('',0)});}
    try {
      if(req.headers.host!==host || !config || now()>=config.until) return out(404);
      const mac=(tag,s)=>createHmac('sha256',config.secret).update('tl-owner-probe-v1\0'+tag+'\0'+s).digest('base64url');
      if(!req.url?.startsWith('/')||req.url.startsWith('//')||req.url.length>6500) return out(404);
      const url=new URL(req.url,origin);
      const endpoints = route==='owner' ? [entry,'/api/owner'] :
        route==='callback' ? [new URL(callback).pathname,'/api/owner-callback'] : [];
      if(url.origin!==origin || !endpoints.includes(url.pathname)) return out(404);
      if(route==='owner'){
        if(url.searchParams.size) return out(404);
        if(req.method==='GET'){
          const jsHash=createHash('sha256').update(pageJs).digest('base64');
          return out(200,landing,{'Content-Type':'text/html; charset=utf-8','Content-Security-Policy':
            headers['Content-Security-Policy']+"; form-action 'self'; script-src 'sha256-"+jsHash+"'"});
        }
        if(req.method!=='POST'||req.headers.origin!==origin||
           !/^application\/x-www-form-urlencoded(?:;|$)/i.test(req.headers['content-type']??'')) return out(404);
        let b='';
        for await(const chunk of req){b+=chunk.toString();if(b.length>55)return out(404);}
        const match=/^invite=([A-Za-z0-9_-]{43})$/.exec(b);
        if(!match)return out(404);
        const inviteHash=digest(match[1]);
        const kind=equal(inviteHash,config.invite)?'owner':equal(inviteHash,config.preflight)?'probe':null;
        if(!kind)return out(404);
        if(!await claimOnce(ns+'owner_invite',inviteHash,config.until)) return out(409,'invite_used');
        const state=randomBytes(32).toString('base64url'), until=Math.min(now()+300000,config.until);
        report('owner_redirect_issued');
        const signed=state+'.'+until+'.'+kind;
        const target=new URL('https://id.ctrader.com/my/settings/openapi/grantingaccess/');
        target.search=new URLSearchParams({client_id:config.client,redirect_uri:callback,scope:'accounts',product:'web',state});
        return out(303,'',{Location:target.href,'Set-Cookie':cookie(signed+'.'+mac('cookie',signed),Math.ceil((until-now())/1000))});
      }
      if(req.method!=='GET') return out(404);
      const cookies=(req.headers.cookie??'').split(';').map(x=>x.trim()).filter(x=>x.startsWith(cookieName+'='));
      if(cookies.length!==1) return out(404);
      const [original,ends,kind,sig,...extra]=cookies[0].slice(cookieName.length+1).split('.');
      const until=Number(ends);
      if(extra.length||!valid(original)||!Number.isSafeInteger(until)||until<=now()||until>config.until||
         !['owner','probe'].includes(kind)||!equal(sig,mac('cookie',original+'.'+ends+'.'+kind))) return out(404);
      const states=url.searchParams.getAll('state'), codes=url.searchParams.getAll('code');
      if(states.length!==1 || !equal(states[0],original)) return result(400,'state_rejected');
      if(codes.length!==1||url.searchParams.size!==2||!codes[0]||codes[0].length>2048||/[\x00-\x20\x7f]/.test(codes[0])) return result(400,'code_missing_or_invalid');
      if(!await claimOnce(ns+'flow',original,until) || !await claimOnce(ns+'code',mac('code',codes[0]),now()+120000))
        return result(409,'replay_rejected');
      if(now()>=until)return result(400,'expired');
      if(kind==='probe')return result(403,'probe_no_exchange');
      try {
        const lease=await exchange({code:codes[0],redirectUri:callback,scope:'accounts'});
        if(lease?.scope!=='accounts'||now()>=until) return result(403,'view_not_attested');
      } catch (e) {
        return result(403,e?.message==='preview_broker_view_not_attested'?'view_not_attested':'exchange_or_provider_failed');
      }
      return result(200,'state_matched__scope_view_verified');
    } catch { return out(503,'test_unavailable'); }
  };
}
const client=process.env.PREVIEW_CTRADER_CLIENT_ID,secret=process.env.PREVIEW_CTRADER_CLIENT_SECRET;
let handler=(_req,res)=>{res.writeHead(404,headers);res.end();};
if(process.env.VERCEL_ENV==='production'&&/^[A-Za-z0-9_-]{1,128}$/.test(client??'')&&
   secret&&valid(admissionDigest)&&Date.now()<admissionEnds){
  try{
    const gateway = new CTraderGateway(client,secret);
    const ports=createStrictBrokerPorts({clientId:client,clientSecret:secret,upstream:{
      channel(isLive){
        if(isLive)return {request:async()=>{throw new Error('demo_only');}};
        // Return a promise from BOTH branches for the allSettled adapter.
        return gateway.channel(false);
      },
    }});
    handler=makeOwnerCheck({config:{client,secret,invite:admissionDigest,preflight:preflightDigest,until:admissionEnds},
      claimOnce:redisClaimOnce({origin:process.env.KV_REST_API_URL,token:process.env.KV_REST_API_TOKEN}),
      exchange:async input=>{
        const lease=await ports.exchange(input);
        const granted=await ports.accounts(lease.access);
        if(!granted.length||granted.some(a=>a.isLive!==false)) throw new Error('preview_broker_view_not_attested');
        return {scope:lease.scope};
      },report:s=>console.log('TL_CTRADER_OWNER_CHECK='+s)});
  }catch{}
}
export {handler as runtimeOwnerCheck};
