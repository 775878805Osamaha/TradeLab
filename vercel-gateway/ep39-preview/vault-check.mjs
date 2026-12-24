import {createReadLeaseVault} from '../preview-ctrader-host/read-data/read-lease.mjs';
import {randomBytes} from 'node:crypto';

// Never use request data, real provider grants or network storage in this check.
export async function checkLease(env){
  if(env.VERCEL_ENV!=='preview'||env.VERCEL_PROJECT_ID!=='prj_5IwFEeLP9unCEBYWaKXcFvaGfbgm')return false;
  let key;
  try{
    key=Buffer.from(env.TL_EP39_PREVIEW_B_VAULT_KEY_B64,'base64');
    if(key.length!==32||key.equals(Buffer.alloc(32))||key.toString('base64')!==env.TL_EP39_PREVIEW_B_VAULT_KEY_B64)return false;
    const rows=new Map();
    const store={read:async id=>rows.get(id)??null,compareAndSet:async(id,old,value)=>{
      if((rows.get(id)??null)!==old)return false;
      rows.set(id,value);return true;
    }};
    let clock=Date.now();
    const open=()=>createReadLeaseVault({key,store,lifeMs:1000,now:()=>clock,
      attest:async()=>({permissionScope:0,accounts:[{accountId:'1',isLive:false}]})});
    const grant={access:randomBytes(32).toString('hex'),refresh:randomBytes(32).toString('hex'),until:clock+120000};
    const issue=async()=> (await open().admit({accountId:'1',grant})).sessionId;
    const a=await issue(),b=await issue(),c=await issue();
    if(!await open().use(a,x=>x.access===grant.access)||!await open().revoke(a))return false;
    const denied=async (op,reason)=>{try{await op();return false;}catch(e){return e.message===reason;}};
    if(!await denied(()=>open().active(a),'reauthorization_required'))return false;
    const corrupt=rows.get(a);
    rows.set(c,corrupt);
    if(!await denied(()=>open().revoke(c),'vault_corrupt')||rows.get(c)!==corrupt)return false;
    clock+=1000;
    return await denied(()=>open().active(b),'reauthorization_required');
  }catch{return false;}finally{key?.fill(0);}
}

// Operator-enabled diagnostic for a protected deployment only. No user input,
// no writes, no existing identifiers and no raw REST results in responses.
export async function probeReadScope(env,fetcher=fetch){
  if(env.VERCEL_ENV!=='preview'||env.VERCEL_PROJECT_ID!=='prj_5IwFEeLP9unCEBYWaKXcFvaGfbgm'||
     env.TL_EP39_PREVIEW_B_STORAGE!=='shared-restricted')return 'not_configured';
  const url=env.TL_EP39_PREVIEW_B_REDIS_URL;
  const token=env.TL_EP39_PREVIEW_B_REDIS_TOKEN;
  if(typeof url!=='string'||!/^https:\/\/[a-z0-9-]+\.upstash\.io$/.test(url)||
     typeof token!=='string'||!/^[-A-Za-z0-9_+/=]{16,2048}$/.test(token)||
     env.KV_REST_API_TOKEN||env.KV_REST_API_READ_ONLY_TOKEN||env.REDIS_URL||env.KV_URL)
    return 'invalid_binding';
  const nonce=randomBytes(32).toString('base64url');
  async function read(prefix){
    const res=await fetcher(url,{method:'POST',redirect:'error',cache:'no-store',
      signal:AbortSignal.timeout(3000),headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},
      body:JSON.stringify(['GET',prefix+nonce])});
    const body=await res.json();
    if(!body||Object.keys(body).length!==1)return 'unknown';
    if(res.status===200&&body.result===null)return 'allowed';
    if([200,400,403].includes(res.status)&&typeof body.error==='string'&&/^NOPERM\b/i.test(body.error))
      return 'denied';
    return 'unknown';
  }
  try{
    if(await read('tl-preview:ep39-b:demo-view-vault:')!=='allowed')return 'read_unconfirmed';
    const outside=await read('tl-preview:demo-view-vault:');
    return outside==='denied'?'get_scope_verified':outside==='allowed'?'scope_too_broad':'denial_unconfirmed';
  }catch{return 'read_unconfirmed';}
}
