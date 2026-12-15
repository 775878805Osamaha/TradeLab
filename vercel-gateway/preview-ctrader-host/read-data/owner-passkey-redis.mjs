// Private Redis ports for an operator-enrolled owner passkey. This adapter
// cannot enroll or replace a credential. It has no URL exposed to a client.
const ns='tl-preview:{owner-data-v1}:passkey:';
const hex=/^[a-f0-9]{64}$/;
const opaque=/^[A-Za-z0-9_-]{43}$/;
const b64=/^[A-Za-z0-9_-]{1,4096}$/;
const positive=x=>Number.isSafeInteger(x)&&x>0;
const fail=()=>{throw Error('owner_passkey_store_unavailable');};
const consume='local v=redis.call("GET",KEYS[1]); if not v then return false end; redis.call("DEL",KEYS[1]); return v';
const commit=[
 'local t=redis.call("TIME");',
 'local ms=tonumber(t[1])*1000+math.floor(tonumber(t[2])/1000);',
 'if ms>=tonumber(ARGV[3]) or redis.call("GET",KEYS[1])~=ARGV[1] then return 0 end;',
 'redis.call("SET",KEYS[1],ARGV[2],"KEEPTTL");return 1',
].join(' ');

export function createRedisOwnerPasskeyStore({origin,token,installation,fetcher=fetch}={}){
  const u=new URL(origin);
  if(u.origin!==origin||u.protocol!=='https:'||!/^[a-z0-9-]+\.upstash\.io$/.test(u.hostname)||
      typeof token!=='string'||token.length<16||/\s/.test(token)||
      typeof installation!=='string'||!opaque.test(installation))throw Error('owner_passkey_store_config');
  // This is a private deployment pin, not a route parameter or account claim.
  const key=ns+installation+':enrollment';
  const challengeKey=id=>typeof id==='string'&&hex.test(id)
    ? ns+installation+':challenge:'+id : fail();
  async function command(parts,signal){
    const budget=AbortSignal.timeout(3000);
    try{
      const response=await fetcher(origin,{method:'POST',redirect:'error',cache:'no-store',
        headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},
        body:JSON.stringify(parts),signal:signal?AbortSignal.any([budget,signal]):budget});
      signal?.throwIfAborted();
      if(!response.ok)fail();
      const data=await response.json();
      if(data?.error||!Object.hasOwn(data??{},'result'))fail();
      return data.result;
    }catch{signal?.throwIfAborted();fail();}
  }
  async function record(signal){
    const raw=await command(['GET',key],signal);
    if(raw===null)return null;
    if(typeof raw!=='string'||raw.length>6000)fail();
    let parsed;
    try{parsed=JSON.parse(raw);}catch{fail();}
    if(!parsed||typeof parsed!=='object'||Array.isArray(parsed))fail();
    return {raw,parsed};
  }
  return {
    async readOwner(signal){
      const entry=await record(signal),parsed=entry?.parsed;
      if(parsed?.enabled!==true)return null;
      const encoded=parsed.credential?.publicKey;
      if(typeof encoded!=='string'||!b64.test(encoded))fail();
      const publicKey=Buffer.from(encoded,'base64url');
      if(publicKey.toString('base64url')!==encoded||publicKey.length>2048)fail();
      return {...parsed,credential:{...parsed.credential,publicKey:new Uint8Array(publicKey)}};
    },
    async saveChallenge(id,data,ttl,signal){
      const c=challengeKey(id),raw=JSON.stringify(data);
      if(!positive(ttl)||ttl>120000||typeof raw!=='string'||raw.length>2200)fail();
      return await command(['SET',c,raw,'NX','PX',String(ttl)],signal)==='OK';
    },
    async claim(id,signal){
      const raw=await command(['EVAL',consume,1,challengeKey(id)],signal);
      if(raw==null||raw===false)return null;
      if(typeof raw!=='string'||raw.length>2200)fail();
      try{return JSON.parse(raw);}catch{fail();}
    },
    async commitVerified(expected,signal){
      const entry=await record(signal),a=entry?.parsed;
      if(a?.enabled!==true||a.demo!==true||a.permission!=='SCOPE_VIEW'||
         !positive(a.revision)||a.revision===Number.MAX_SAFE_INTEGER||
         a.epoch!==expected.epoch||a.revision!==expected.revision||
         a.owner!==expected.owner||a.account!==expected.account||
         a.credential?.id!==expected.credentialId||a.credential.counter!==expected.counter||
         !positive(expected.expires)||!Number.isSafeInteger(expected.nextCounter)||
         expected.nextCounter<expected.counter||expected.nextCounter>0xffffffff)return false;
      const next=JSON.stringify({...a,revision:a.revision+1,
        credential:{...a.credential,counter:expected.nextCounter}});
      if(next.length>6000)fail();
      return await command(['EVAL',commit,1,key,entry.raw,next,String(expected.expires)],signal)===1;
    },
  };
}
