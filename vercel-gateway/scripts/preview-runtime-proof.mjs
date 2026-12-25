// Temporary, protected, fixed-input QA bundle only. No enrollment, operator,
// real session selector, token exchange or network access to a broker.
import {randomBytes,createHash} from 'node:crypto';
import {previewRegistrationPorts} from './private-registration/preview-runtime.mjs';
import {registrationPin} from './private-registration/registration-pin.mjs';
import {identityPrefix,identityStages} from './private-registration/identity-stages.mjs';
import {previewStorage} from '../preview-ctrader-host/vercel/preview-storage.mjs';
import {createReadLeaseVault,createRedisVaultStore} from '../preview-ctrader-host/read-data/read-lease.mjs';
const hash=s=>createHash('sha256').update(s).digest();
const nonce=()=>randomBytes(32).toString('base64url');
const vault='tl-preview:ep39-b:demo-view-vault:';

export async function runtimeProof(env,deadline,run,transport=fetch){
  const checks={};
  function requireCheck(name,ok){
    checks[name]=ok===true;
    if(!checks[name])throw Error('unconfirmed');
  }
  let key;
  try{
    requireCheck('shortWindow',Number.isSafeInteger(deadline)&&deadline>Date.now()&&deadline-Date.now()<=300000&&
      typeof run==='string'&&/^[0-9a-f]{64}$/.test(run));
    const binding=previewStorage(env);
    let serving=false,verifications=0;
    // Force every operation into synthetic subtrees, including the lock.
    const fetcher=async(url,options)=>{
      const a=JSON.parse(options.body),k=a[1],prefix=k.startsWith(vault)?vault:identityPrefix;
      if(Date.now()>=deadline||url!==binding.origin||!k.startsWith(prefix)||
         options.headers.Authorization!=='Bearer '+(prefix===vault?binding.token:env.TL_EP39_PREVIEW_B_IDENTITY_TOKEN))
        throw Error('scope');
      if(!(a[0]==='GET'&&a.length===2||a[0]==='SET'&&a.length===6&&(
        a[3]==='NX'&&a[4]==='PX'&&Number(a[5])>0&&Number(a[5])<=301000&&(!serving||prefix===identityPrefix)||
        prefix===identityPrefix&&a[2]==='used'&&a[3]==='IFEQ'&&a[5]==='KEEPTTL')))throw Error('operation');
      a[1]=prefix+'qa:'+run+':'+k.slice(prefix.length);
      return transport(url,{...options,body:JSON.stringify(a)});
    };
    const demo=async()=>{verifications++;return {permissionScope:'SCOPE_VIEW',accounts:[{accountId:'1',isLive:false}]};};
    const open=()=>previewRegistrationPorts(env,{fetcher,attest:demo});
    const reader=open();
    key=Buffer.from(env.TL_EP39_PREVIEW_B_VAULT_KEY_B64,'base64');
    const store=createRedisVaultStore({...binding,fetcher});
    requireCheck('once',await store.compareAndSet(hash(run).toString('base64url'),null,'used',deadline+500));
    const writer=createReadLeaseVault({key,store,lifeMs:60000,attest:demo});
    const until=Date.now()+95000;
    const seed=()=>writer.admit({accountId:'1',grant:{access:nonce(),refresh:nonce(),until}});
    const [{sessionId:a},{sessionId:b}]=await Promise.all([seed(),seed()]);
    serving=true;
    requireCheck('offlineInventory',await reader.market.inspectStored(a,'1')==='present_unverified'&&verifications===2);
    requireCheck('unrelatedAccount',await reader.market.inspectStored(a,'2')==='unknown'&&verifications===2);
    const first=await reader.market.verifiedAccessWindow(a,'1');
    requireCheck('safeDeadline',first?.expires===until-60000);
    const install=nonce(),sessionId=nonce(),appChallenge=nonce(),scope=hash(nonce()).toString('hex');
    const stages=ports=>identityStages({installation:install,sessionId,appChallenge,command:ports.stageCommand});
    const bindingFor=w=>registrationPin(scope)(w.version);
    const save=async id=>stages(reader).save(install,id,{binding:bindingFor(first),expires:first.expires},120000);
    const left=hash(nonce()).toString('hex'),right=hash(nonce()).toString('hex');
    requireCheck('cappedStages',await save(left)&&await save(right));
    async function verify(id,ref){
      const fresh=open(),window=await fresh.market.verifiedAccessWindow(ref,'1');
      const row=await stages(fresh).take(install,id);
      return {present:!!row,accepted:!!window&&!!row&&row.binding===bindingFor(window)&&row.expires===window.expires};
    }
    const changed=await verify(left,b);
    requireCheck('sameDemoDifferentLeaseRejected',changed.present&&!changed.accepted);
    requireCheck('sameLeaseReopened',(await verify(right,a)).accepted);
    requireCheck('noSecondClaim',!(await verify(right,a)).present);
    requireCheck('noLateWrites',Date.now()<deadline);
    return {status:'synthetic_only',checks};
  }catch{return {status:'blocked',checks};}
  finally{key?.fill(0);}
}
