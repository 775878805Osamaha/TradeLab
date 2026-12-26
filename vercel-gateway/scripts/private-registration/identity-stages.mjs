// Preview only. A stage is disposable. This port cannot install credentials,
// create an operator, grant account access or change persistent custody.
import {createHash} from 'node:crypto';
import {previewStorage} from '../../preview-ctrader-host/vercel/preview-storage.mjs';

export const identityPrefix='tl-preview:ep39-b:identity:';
const opaque=x=>typeof x==='string'&&/^[\w-]{43}$/.test(x);
const fail=()=>{throw Error('identity_unavailable')};

export function identityCommand(env,fetcher=fetch){
  const {origin,token:vault}=previewStorage(env);
  const token=env.TL_EP39_PREVIEW_B_IDENTITY_TOKEN;
  if(typeof token!=='string'||!/^[-A-Za-z0-9_+/=]{16,2048}$/.test(token)||token===vault)fail();
  return async(args,signal)=>{
    try{
      if(!['GET','SET'].includes(args[0])||!args[1].startsWith(identityPrefix))fail();
      const timeout=AbortSignal.timeout(3000);
      const res=await fetcher(origin,{method:'POST',redirect:'error',cache:'no-store',
        signal:signal?AbortSignal.any([timeout,signal]):timeout,
        headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},body:JSON.stringify(args)});
      const x=await res.json();
      signal?.throwIfAborted();
      if(res.status!==200||!x||Object.keys(x).length!==1||!Object.hasOwn(x,'result'))fail();
      if(args[0]==='SET'&&x.result!==null&&x.result!=='OK')fail();
      return x.result;
    }catch{fail();}
  };
}

export function identityStages({installation,sessionId,appChallenge,command,now=Date.now}){
  if(![installation,sessionId,appChallenge].every(opaque)||typeof command!=='function')fail();
  const base=identityPrefix+'stage:'+createHash('sha256')
    .update(JSON.stringify([installation,sessionId,appChallenge])).digest('hex')+':';
  function key(lane,id){
    if(lane!==installation||typeof id!=='string'||!/^[a-f0-9]{64}$/.test(id))fail();
    return base+id;
  }
  const live=row=>Number.isSafeInteger(row?.expires)&&row.expires>now()&&row.expires-now()<=120000;
  return Object.freeze({
    async save(lane,id,row,ttl,signal){
      signal?.throwIfAborted();
      if(!live(row)||!Number.isSafeInteger(ttl)||ttl<1||ttl>120000)return false;
      const ms=Math.min(ttl,row.expires-now()),raw=JSON.stringify(row);
      if(ms<1||Buffer.byteLength(raw)>5500)return false;
      const result=await command(['SET',key(lane,id),raw,'NX','PX',String(ms)],signal);
      signal?.throwIfAborted();
      return result==='OK'&&live(row);
    },
    async take(lane,id,signal){
      signal?.throwIfAborted();
      const k=key(lane,id),raw=await command(['GET',k],signal);
      if(raw===null||raw==='used')return null;
      if(typeof raw!=='string'||Buffer.byteLength(raw)>5500)fail();
      let row;
      try{row=JSON.parse(raw);}catch{fail();}
      if(!live(row))return null;
      signal?.throwIfAborted();
      // KEEPTTL avoids extending the original deadline on delayed responses.
      const result=await command(['SET',k,'used','IFEQ',raw,'KEEPTTL'],signal);
      signal?.throwIfAborted();
      return result==='OK'&&live(row)?row:null;
    },
  });
}
