// Only imported by temporary, protected operator bundles. No caller-supplied
// keys, sessions or data. Each bundle pair has a fixed short execution window.
import {randomBytes,createHash} from 'node:crypto';
import {previewStorage} from '../preview-ctrader-host/vercel/preview-storage.mjs';
import {createRedisVaultStore,createReadLeaseVault} from '../preview-ctrader-host/read-data/read-lease.mjs';
import {probeReadScope} from '../ep39-preview/vault-check.mjs';
const prefix='tl-preview:ep39-b:demo-view-vault:';
const nonce=()=>randomBytes(32).toString('base64url');
const digest=x=>createHash('sha256').update(x).digest('hex');
const denied=async(fn,msg)=>{try{await fn();return false;}catch(e){return e.message===msg;}};
export async function runProof(env,{run,phase,deadline}={}){
  const checks={};
  let key;
  function check(name,ok){checks[name]=ok===true;if(!checks[name])throw Error('stop');}
  try{
    const binding=previewStorage(env);
    check('window',typeof run==='string'&&/^[a-f0-9]{64}$/.test(run)&&
      ['write','restore'].includes(phase)&&Number.isSafeInteger(deadline)&&deadline>Date.now()&&deadline-Date.now()<=600000);
    key=Buffer.from(env.TL_EP39_PREVIEW_B_VAULT_KEY_B64,'base64');
    check('binding',key.length===32&&!key.equals(Buffer.alloc(32))&&key.toString('base64')===env.TL_EP39_PREVIEW_B_VAULT_KEY_B64);
    check('reads',await probeReadScope(env)==='get_scope_verified');
    async function call(args,negative=false){
      const res=await fetch(binding.origin,{method:'POST',redirect:'error',cache:'no-store',signal:AbortSignal.timeout(3000),
        headers:{Authorization:'Bearer '+binding.token,'Content-Type':'application/json'},body:JSON.stringify(args)});
      const x=await res.json();
      if(!x||Object.keys(x).length!==1)throw Error('shape');
      if(negative)return [200,400,403].includes(res.status)&&/^NOPERM\b/i.test(x.error);
      if(res.status!==200||!Object.hasOwn(x,'result'))throw Error('command');
      return x.result;
    }
    const slot=prefix+'qa:'+run;
    const store=createRedisVaultStore(binding);
    const open=(opts={})=>createReadLeaseVault({store,key,lifeMs:180000,
      attest:async()=>({permissionScope:'SCOPE_VIEW',accounts:[{accountId:'1',isLive:false}]}),...opts});
    if(phase==='restore'){
      const receipt=await call(['GET',slot]);
      check('receipt',typeof receipt==='string');
      const {id,hash}=JSON.parse(receipt);
      check('coldRestore',await open().use(id,g=>digest(g.access)===hash&&g.accountId==='1'));
      check('retire',await open().revoke(id));
      check('noReplay',await denied(()=>open().active(id),'reauthorization_required'));
      return {phase,checks,complete:true};
    }
    const marker=slot+':once';
    check('first',await call(['SET',marker,'locked','NX','EX','300'])==='OK');
    for(const [i,out] of ['tl-preview:demo-view-vault:','tl-preview:ep39-b:passkey:','tl-acl-negative:'].entries())
      check('outside'+i,await call(['SET',out+'qa:'+nonce(),'test','NX','EX','5'],true));
    const k=prefix+'qa:'+nonce();
    check('nx',await call(['SET',k,'one','NX','EX','10'])==='OK'&&
      await call(['SET',k,'two','NX','EX','10'])===null&&await call(['GET',k])==='one');
    const race=await Promise.all(['A','B'].map(x=>call(['SET',k,x,'IFEQ','one','PX','10000'])));
    check('atomic',race.filter(x=>x==='OK').length===1&&race.includes(null)&&
      await call(['GET',k])===['A','B'][race.indexOf('OK')]);
    const grant={access:nonce(),refresh:nonce(),until:Date.now()+300000};
    const issue=async(v,values=grant)=>(await v.admit({accountId:'1',grant:values})).sessionId;
    const id=await issue(open()),row=await store.read(id);
    const bytes=Buffer.from(row,'base64url');
    check('sealed',[grant.access,grant.refresh].every(x=>!bytes.includes(x)&&!row.includes(x)));
    check('wrongKey',await denied(()=>open({key:randomBytes(32)}).revoke(id),'vault_corrupt')&&await store.read(id)===row);
    const second=await issue(open()),old=await store.read(second);
    const changed=Buffer.from(old,'base64url');
    check('distinctIV',!bytes.subarray(0,12).equals(changed.subarray(0,12)));
    changed[28]^=1;
    const bad=changed.toString('base64url');
    check('tamper',await store.compareAndSet(second,old,bad,Date.now()+15000)&&
      await denied(()=>open().revoke(second),'vault_corrupt')&&await store.read(second)===bad);
    let attempts=0;
    const opts={refresh:async()=>{attempts++;throw Error('ambiguous');}};
    const expiring=await issue(open(),{...grant,access:nonce(),refresh:nonce(),until:Date.now()+30000});
    const tryRefresh=()=>open(opts).use(expiring,()=>true);
    const results=await Promise.allSettled([tryRefresh(),tryRefresh()]);
    check('refreshFence',results.every(x=>x.status==='rejected')&&await denied(tryRefresh,'reauthorization_required')&&attempts===1);
    const short=await issue(open({lifeMs:1500}));
    await open().active(short);
    await new Promise(resolve=>setTimeout(resolve,2200));
    check('expired',await denied(()=>open().active(short),'session_missing'));
    check('handover',await call(['SET',slot,JSON.stringify({id,hash:digest(grant.access)}),'NX','EX','160'])==='OK');
    return {phase,checks,complete:true};
  }catch{return {checks,complete:false};}finally{key?.fill(0);}
}
