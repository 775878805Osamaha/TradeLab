// Private, unmounted Fetch adapter. A trusted host supplies the installation
// pins and authenticates its own browser session on every authority check.
import {ownerPasskeyOrigin as origin} from '../../preview-ctrader-host/read-data/owner-passkey-proof.mjs';
import {createPrivatePasskeyRegistrar,privatePasskeyAuthority} from '../owner-passkey-enroll.mjs';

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

export function protectedRegistration({authority,sessionId,appChallenge,stageCommand,store,custody,authenticate,now=Date.now}){
  const expected=privatePasskeyAuthority(authority);
  if(!expected||!opaque(sessionId)||!opaque(appChallenge)||typeof store?.installInitial!=='function'||
     typeof authenticate!=='function'||typeof custody?.registrationAuthority!=='function')
    throw Error('missing_registration_authority');
  const matches=value=>Object.keys(expected).every(k=>value?.[k]===expected[k]);
  // The browser cannot choose the verifier digest. Only independently pinned
  // server sessions can select a stage. Final custody remains an atomic port.
  const stages=stageCommand===undefined?store:identityStages({
    installation:expected.installation,sessionId,appChallenge,command:stageCommand,now});
  const boundStore={
    save:(lane,id,row,ttl,signal)=>stages.save(lane,id,{...row,sessionId,appChallenge},ttl,signal),
    async take(lane,id,signal){
      const row=await stages.take(lane,id,signal);
      return row?.sessionId===sessionId&&row.appChallenge===appChallenge?row:null;
    },
    installInitial:(value,signal)=>store.installInitial(value,signal),
  };
  const registrar=createPrivatePasskeyRegistrar({store:boundStore,now,async authorizeOperator(request,signal){
    const session=await authenticate(request,signal);
    if(!matches(session)||session.sessionId!==sessionId||session.appChallenge!==appChallenge||session.ownerVerified!==true||session.installationVerified!==true||
       session.demoVerified!==true||!Number.isSafeInteger(session.expires)||
       session.expires<=now()||session.expires-now()>120000||!session.operator)return null;
    const actual=await custody.registrationAuthority(session.operator,signal);
    return matches(actual)&&session.expires>now()?actual:null;
  }});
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
      const result=step==='begin'?await registrar.begin(request,request.signal):
        await registrar[step](request,body,request.signal);
      return result?Response.json(result,{headers}):deny();
    }catch{return deny();}
  };
}
