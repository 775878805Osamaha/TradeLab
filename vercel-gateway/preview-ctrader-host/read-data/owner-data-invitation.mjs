// Operator-only invitation authority. This creates no public issuance route.
import {createHash,randomBytes,timingSafeEqual} from 'node:crypto';

const ns='tl-preview:{owner-data-v1}:invitation:';
const opaque=/^[A-Za-z0-9_-]{43}$/;
const ownerId=/^[A-Za-z0-9_-]{1,100}$/;
const maxAge=300000;
const digest=s=>createHash('sha256').update(s,'ascii').digest('hex');
const valid=(v,p)=>typeof v==='string'&&p.test(v);
const same=(a,b)=>timingSafeEqual(Buffer.from(a,'ascii'),Buffer.from(b,'ascii'));
const accountId=v=>Number.isSafeInteger(v)&&v>0;
const remove='if redis.call("GET",KEYS[1])~=ARGV[1] then return 0 end; return redis.call("DEL",KEYS[1])';

export function createRedisOwnerInvitationStore({origin,token,fetcher=fetch}={}){
  const u=new URL(origin);
  if(u.origin!==origin||u.protocol!=='https:'||!/^[a-z0-9-]+\.upstash\.io$/.test(u.hostname)||
     typeof token!=='string'||token.length<16||/\s/.test(token))throw Error('owner_invitation_store_config');
  function key(id){
    if(!valid(id,/^[0-9a-f]{64}$/))throw Error('invalid_invitation_id');
    return ns+id;
  }
  async function cmd(parts,signal){
    const timeout=AbortSignal.timeout(3000);
    const r=await fetcher(origin,{method:'POST',redirect:'error',cache:'no-store',
      headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},
      body:JSON.stringify(parts),signal:signal?AbortSignal.any([timeout,signal]):timeout});
    if(!r.ok)throw Error('owner_invitation_unavailable');
    const data=await r.json();
    if(data?.error||!Object.hasOwn(data??{},'result'))throw Error('owner_invitation_unavailable');
    return data.result;
  }
  return {
    async put(id,raw,ttl,signal){
      if(typeof raw!=='string'||raw.length>420||!Number.isSafeInteger(ttl)||ttl<1||ttl>maxAge)
        throw Error('owner_invitation_record');
      return await cmd(['SET',key(id),raw,'NX','PX',String(ttl)],signal)==='OK';
    },
    read:(id,signal)=>cmd(['GET',key(id)],signal),
    async consume(id,expected,signal){
      return await cmd(['EVAL',remove,1,key(id),expected],signal)===1;
    },
  };
}

export function createOwnerDataInvitations({store,authorizeIssuer,now=Date.now}={}){
  if(typeof store?.put!=='function'||typeof store?.read!=='function'||
     typeof store?.consume!=='function'||typeof authorizeIssuer!=='function')
    throw Error('owner_invitation_config');
  const admitted=v=>valid(v?.owner,ownerId)&&accountId(v.account)&&
    v.demo===true&&v.permission==='SCOPE_VIEW';
  async function read(invite,signal){
    if(!valid(invite,opaque))return null;
    const id=digest(invite),raw=await store.read(id,signal);
    if(typeof raw!=='string'||raw.length>420)return null;
    try{
      const r=JSON.parse(raw),left=r.expiresUtcMs-now();
      return admitted(r)&&valid(r.challenge,opaque)&&Number.isSafeInteger(left)&&left>0&&left<=maxAge
        ?{id,raw,r}:null;
    }catch{return null;}
  }
  return {
    async issue(operator,{challenge},signal){
      signal?.throwIfAborted();
      if(!valid(challenge,opaque))return null;
      const a=await authorizeIssuer(operator,signal);
      signal?.throwIfAborted();
      if(!admitted(a))return null;
      const invite=randomBytes(32).toString('base64url'),expiresUtcMs=now()+maxAge;
      const raw=JSON.stringify({owner:a.owner,account:a.account,challenge,demo:true,
        permission:'SCOPE_VIEW',expiresUtcMs});
      if(!await store.put(digest(invite),raw,maxAge,signal))return null;
      signal?.throwIfAborted();
      return {invite,expiresUtcMs};
    },
    async consume(_context,{invite,challenge},signal){
      signal?.throwIfAborted();
      if(!valid(challenge,opaque))return null;
      const match=await read(invite,signal);
      if(!match||!same(match.r.challenge,challenge))return null;
      if(!await store.consume(match.id,match.raw,signal)||match.r.expiresUtcMs<=now())return null;
      signal?.throwIfAborted();
      return match.r;
    },
    async revoke(operator,{invite},signal){
      signal?.throwIfAborted();
      const a=await authorizeIssuer(operator,signal);
      if(!admitted(a))return false;
      const match=await read(invite,signal);
      if(!match||match.r.owner!==a.owner||match.r.account!==a.account)return false;
      signal?.throwIfAborted();
      return store.consume(match.id,match.raw,signal);
    },
  };
}
