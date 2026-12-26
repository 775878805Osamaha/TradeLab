// Operator-built, time-limited Preview bundles only. Writer and reader are
// separate deployments. No endpoint input, production IDs or cTrader traffic.
import {randomBytes,createHash} from 'node:crypto';
import {previewStorage} from '../preview-ctrader-host/vercel/preview-storage.mjs';
import {createReadLeaseVault,createRedisVaultStore} from '../preview-ctrader-host/read-data/read-lease.mjs';
import {identityProof} from './identity-proof.mjs';

const digest=x=>createHash('sha256').update(x).digest('base64url');
const nonce=()=>randomBytes(32).toString('base64url');
const demo={accountId:'1',isLive:false};
const view={permissionScope:'SCOPE_VIEW',accounts:[demo]};
const ns='tl-preview:ep39-b:demo-view-vault:';

export async function resumeProof(env,{phase,run,deadline}={}){
  const checks={};
  function check(k,v){checks[k]=v===true;if(!checks[k])throw Error('unconfirmed');}
  let key;
  try{
    check('window',Number.isSafeInteger(deadline)&&deadline>Date.now()&&deadline-Date.now()<=300000&&
      ['write','restore','boundary'].includes(phase)&&typeof run==='string'&&/^[0-9a-f]{64}$/.test(run));
    const binding=previewStorage(env);
    key=Buffer.from(env.TL_EP39_PREVIEW_B_VAULT_KEY_B64,'base64');
    check('key',key.length===32&&!key.equals(Buffer.alloc(32))&&
      key.toString('base64')===env.TL_EP39_PREVIEW_B_VAULT_KEY_B64);
    let writes=0,refreshes=0;
    // Use the real store and transport, restricting every key further to this
    // random QA subnamespace. Reject any unexpected command or extended TTL.
    const store=createRedisVaultStore({...binding,fetcher:async(url,options)=>{
      const a=JSON.parse(options.body);
      if(Date.now()>=deadline||url!==binding.origin||!a[1].startsWith(ns)||
         !/^[a-zA-Z0-9_-]{43}$/.test(a[1].slice(ns.length)))throw Error('scope');
      a[1]=ns+'qa:'+run+':'+a[1].slice(ns.length);
      if(a[0]==='SET'&&a.length===6&&a[3]==='NX'&&a[4]==='PX'&&Number(a[5])<=300000)writes++;
      else if(a[0]!=='GET'||a.length!==2)throw Error('operation');
      return fetch(url,{...options,body:JSON.stringify(a)});
    }});
    const receipt=digest('proof:'+run),lock=digest(phase+':'+run);
    check('once',await store.compareAndSet(lock,null,'used',deadline+1000));
    const open=(opts={})=>createReadLeaseVault({store,key,lifeMs:210000,
      attest:async()=>view,refresh:()=>{refreshes++;throw Error('unexpected');},...opts});
    if(phase==='boundary'){
      // Separate smoke test, real wall clock. Exercise the last safe instant
      // for a catalog read without ever contacting a market or OAuth endpoint.
      const until=Date.now()+64500;
      const {sessionId:id}=await open({lifeMs:30000}).admit({
        accountId:'1',grant:{access:nonce(),refresh:nonce(),until}});
      const prior=await store.read(id),limit=until-60000;
      const existing=()=>open({existingAccessOnly:true});
      check('safeUntil',await existing().verifiedAccessUntil(id,'1')===limit);
      let reads=0;
      const inspect=()=>existing().use(id,({accountId})=>{reads++;return accountId==='1';});
      check('before',await inspect()&&Date.now()<limit);
      await new Promise(r=>setTimeout(r,Math.max(limit-Date.now()+50,0)));
      check('inMargin',Date.now()>=limit&&Date.now()<until);
      const attempts=await Promise.allSettled([inspect(),inspect(),existing().active(id)]);
      check('closed',attempts.every(r=>r.status==='rejected'&&r.reason.message==='existing_access_only'));
      check('admissionClosed',await existing().verifiedAccessUntil(id,'1')===null);
      check('preserved',reads===1&&writes===2&&refreshes===0&&prior===await store.read(id));
    }else if(phase==='write'){
      const result=await identityProof(env,deadline,run);
      for(const [k,v] of Object.entries(result.checks))check('acl_'+k,v);
      check('isolation',result.complete);
      const access=nonce(),refresh=nonce(),until=Date.now()+180000;
      const {sessionId:id}=await open().admit({grant:{access,refresh,until},accountId:'1'});
      const raw=await store.read(id),bytes=Buffer.from(raw,'base64url');
      check('sealed',[access,refresh].every(v=>!bytes.includes(v)&&!raw.includes(v)));
      const short=await open({lifeMs:1600}).admit({grant:{access:nonce(),refresh:nonce(),until},accountId:'1'});
      check('shortLived',await open().verifiedAccessUntil(short.sessionId,'1')===short.expires);
      const record=JSON.stringify({id,until,shortId:short.sessionId,cipher:digest(raw),accessHash:digest(access)});
      check('receipt',await store.compareAndSet(receipt,null,record,until));
      check('noReplacement',!await store.compareAndSet(receipt,null,'duplicate',until)&&await store.read(receipt)===record);
    }else{
      const {id,shortId,until,cipher,accessHash}=JSON.parse(await store.read(receipt));
      check('shortExpired',await store.read(shortId)===null);
      const raw=await store.read(id);
      check('cipher',typeof raw==='string'&&digest(raw)===cipher);
      const verified=opts=>open(opts).verifiedAccessUntil(id,'1');
      check('cold',await verified({attest:async access=>digest(access)===accessHash?view:null})===until);
      check('wrongKey',await verified({key:randomBytes(32)})===null);
      check('otherAccount',await open().verifiedAccessUntil(id,'2')===null);
      check('trade',await verified({attest:async()=>({...view,permissionScope:'SCOPE_TRADE'})})===null);
      check('live',await verified({attest:async()=>({...view,accounts:[{...demo,isLive:true}]})})===null);
      check('many',await verified({attest:async()=>({...view,accounts:[demo,{...demo,accountId:'2'}]})})===null);
      check('unavailable',await verified({attest:async()=>{throw Error('fixture_timeout');}})===null);
      check('expiredClock',await open({now:()=>until}).inspectExisting(id,'1')==='expired_refresh_unverified');
      check('readOnly',writes===1&&refreshes===0&&await store.read(id)===raw);
    }
    check('onTime',Date.now()<deadline);
    return {complete:true,checks};
  }catch{return {complete:false,checks};}finally{key?.fill(0);}
}
