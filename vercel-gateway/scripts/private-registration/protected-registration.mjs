// Private, unmounted Fetch adapter. A trusted host supplies the installation
// pins and authenticates its own browser session on every authority check.
import {createHash,createHmac,timingSafeEqual} from 'node:crypto';
import {ownerPasskeyOrigin as origin} from '../../preview-ctrader-host/read-data/owner-passkey-proof.mjs';
import {createPrivatePasskeyRegistrar,privatePasskeyAuthority} from '../owner-passkey-enroll.mjs';

import {registrationPin} from './registration-pin.mjs';
import {identityStages} from './identity-stages.mjs';
const opaque=x=>typeof x==='string'&&/^[A-Za-z0-9_-]{43}$/.test(x);
const headers={'Cache-Control':'no-store','Referrer-Policy':'no-referrer',
  'X-Content-Type-Options':'nosniff','Content-Security-Policy':"default-src 'none'; frame-ancestors 'none'"};
const deny=()=>Response.json({error:'unavailable'},{status:403,headers});
const prefix=origin+'/auth/ctrader/preview34/private-registration/';
const routes=new Map(['begin','register','prove'].map(step=>[prefix+step,step]));
const limit=16384;
async function input(request){
  const reader=request.body?.getReader();
  if(!reader)return null;
  const decoder=new TextDecoder('utf-8',{fatal:true});
  let size=0, raw='';
  try{
    while(true){
      const {done,value}=await reader.read();
      if(done)break;
      size+=value.byteLength;
      if(size>limit){await reader.cancel();return null;}
      raw+=decoder.decode(value,{stream:true});
    }
    const data=JSON.parse(raw+decoder.decode());
    return data&&typeof data==='object'&&!Array.isArray(data)?data:null;
  }finally{reader.releaseLock();}
}

export function protectedRegistration({authority,sessionId,appChallenge,stageCommand,store,custody,authenticate,acceptBegin,now=Date.now}){
  const expected=privatePasskeyAuthority(authority);
  if((stageCommand!==undefined&&typeof acceptBegin!=='function')||!expected||!opaque(sessionId)||!opaque(appChallenge)||typeof store?.installInitial!=='function'||
     typeof authenticate!=='function'||typeof custody?.registrationAuthority!=='function')
    throw Error('missing_registration_authority');
  const matches=value=>Object.keys(expected).every(k=>value?.[k]===expected[k]);
  // The browser cannot choose the verifier digest. Only independently pinned
  // server sessions can select a stage. Final custody remains an atomic port.
  const stages=stageCommand===undefined?store:identityStages({
    installation:expected.installation,sessionId,appChallenge,command:stageCommand,now});
  const scope=createHash('sha256').update(JSON.stringify([sessionId,appChallenge,expected])).digest('hex');
  // A new request can shorten the ceremony. Session renewal must never extend it.
  // Keep the deadline private to this request, including its second authority check.
  function forRequest(){
    const pin=registrationPin(scope);
    let deadline=Infinity,binding=scope;
    // The stage store sees neither the opaque server session nor its derived
    // binding. Authenticate the complete stage, including handle and expiry.
    const mac=(id,stage)=>createHmac('sha256',Buffer.from(binding,'hex'))
      .update('private-stage-v1\0'+id+'\0'+JSON.stringify(stage)).digest();
    const boundStore={
      async save(lane,id,row,ttl,signal){
        const expires=Math.min(deadline,row.expires),left=Math.min(ttl,expires-now());
        if(left<1)return false;
        if(row.kind==='register'&&acceptBegin!==undefined&&await acceptBegin(signal)!==true)return false;
        if(expires<=now())return false;
        const {a,...stage}=row;
        if(!matches(a))return false;
        const data={...stage,expires};
        return await stages.save(lane,id,{...data,tag:mac(id,data).toString('hex')},
          Math.min(left,expires-now()),signal)===true&&now()<expires;
      },
      async take(lane,id,signal){
        const saved=await stages.take(lane,id,signal);
        if(typeof saved?.tag!=='string'||!/^[a-f0-9]{64}$/.test(saved.tag))return null;
        const {tag,...row}=saved;
        if(!Number.isSafeInteger(row.expires)||!timingSafeEqual(mac(id,row),Buffer.from(tag,'hex')))return null;
        deadline=Math.min(deadline,row.expires);
        return {...row,a:expected,expires:deadline};
      },
      async installInitial(value,signal){
        const expires=Math.min(deadline,value.expires);
        if(expires<=now())return false;
        // Redis TIME is still authoritative inside the atomic install.
        return await store.installInitial({...value,expires},signal)===true&&now()<expires;
      },
    };
    const registrar=createPrivatePasskeyRegistrar({store:boundStore,now,async authorizeOperator(request,signal){
      const session=await authenticate(request,signal);
      if(!matches(session)||session.sessionId!==sessionId||session.appChallenge!==appChallenge||
         session.ownerVerified!==true||session.installationVerified!==true||session.demoVerified!==true||
         !Number.isSafeInteger(session.expires)||session.expires<=now()||session.expires-now()>120000||
         !session.operator)return null;
      if(stageCommand!==undefined){
        binding=pin(session.leaseVersion);
        if(!binding)return null;
      }
      deadline=Math.min(deadline,session.expires);
      const actual=await custody.registrationAuthority(session.operator,signal);
      return matches(actual)&&deadline>now()?actual:null;
    }});
    return async (request,step,body)=>{
      const result=step==='begin'?await registrar.begin(request,request.signal):
        await registrar[step](request,body,request.signal);
      request.signal.throwIfAborted();
      const left=deadline-now();
      if(!result||left<=0)return deny();
      if(result.options)result.options.timeout=Math.min(result.options.timeout,left);
      return Response.json(result,{headers});
    };
  }
  return async request=>{
    try{
      const step=routes.get(request.url), h=request.headers;
      if(!step||request.method!=='POST'||h.get('origin')!==origin||
         h.get('sec-fetch-site')!=='same-origin'||h.get('content-type')!=='application/json'||
         h.has('authorization')||h.has('content-encoding')||Number(h.get('content-length'))>limit)
        return deny();
      const body=await input(request);
      if(!body)return deny();
      if(step==='begin'?Object.keys(body).length!==0:
        Object.keys(body).length!==2||typeof body.handle!=='string'||!body.response)return deny();
      return await forRequest()(request,step,body);
    }catch{return deny();}
  };
}
