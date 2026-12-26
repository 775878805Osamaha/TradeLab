// Offline test only. WebAuthn, browser flow, encrypted tickets, session indices
// and Redis are real implementations. Owner, phone and broker are fixtures.
import assert from 'node:assert/strict';
import {createHash,randomBytes} from 'node:crypto';
import {createReadLeaseVault} from '../../preview-ctrader-host/read-data/read-lease.mjs';
import {createDurableOwnerAdmission} from '../../preview-ctrader-host/read-data/durable-owner-admission.mjs';
import {createOwnerHandoff,createDurableOwnerDelivery,createRedisOwnerHandoffStore} from '../../preview-ctrader-host/read-data/owner-data-handoff.mjs';
import {createOwnerDataRedeem} from '../../preview-ctrader-host/read-data/owner-data-http.mjs';
import {ownerPasskeyOrigin as origin} from '../../preview-ctrader-host/read-data/owner-passkey-proof.mjs';
import {trustedAdmission} from '../../preview-ctrader-host/vercel/trusted-admission.mjs';
import {createProtectedResume} from '../../preview-ctrader-host/vercel/owner-self-service-candidate.mjs';

const nonce=()=>randomBytes(32).toString('base64url');
const digest=x=>createHash('sha256').update(x).digest('base64url');
const base=origin+'/auth/ctrader/preview34/';
const connect=base+'owner-connect';
export async function offlineResume({proof,store,command,pins}){
  const {installation,owner,account}=pins;
  const record=await store.readOwner();
  assert.equal(record.owner,owner);
  const redis={origin:'https://offline.upstash.io',token:'offline-test-token',
    fetcher:async(_,{body})=>Response.json({result:await command(JSON.parse(body))})};
  const settings={key:randomBytes(32),lifeMs:90000,store:{
      read:id=>command(['GET','offline:lease:'+id]),
      compareAndSet:async(id,before,after,until)=>before===null&&
        await command(['SET','offline:lease:'+id,after,'NX','PX',until-Date.now()])==='OK'},
    attest:async()=>({permissionScope:'SCOPE_VIEW',accounts:[{accountId:String(account),isLive:false}]})};
  const existing=createReadLeaseVault({...settings,existingAccessOnly:true});
  let seeds=0;
  const admission=createDurableOwnerAdmission({...redis,redisToken:redis.token,mobileKey:randomBytes(32),
    authorizeCallback:async()=>({owner,account,scope:'accounts',code:nonce(),expires:Date.now()+30000,
      redirectUri:base+'callback'}),
    market:{assertSessionActive:existing.active,verifiedAccessUntil:existing.verifiedAccessUntil,
      revokeSession:()=>assert.fail('unexpected revoke'),
      exchangeAdmittedCode:async()=>{
        assert.equal(++seeds,1);
        return createReadLeaseVault(settings).admit({accountId:String(account),
          grant:{access:nonce(),refresh:nonce(),until:Date.now()+200000}});
      }}});
  const seeded=await admission.completeOwnerGrant({},{});
  const delivery=createDurableOwnerDelivery({admission,handoff:createOwnerHandoff({
    store:createRedisOwnerHandoffStore(redis),encryptionKey:randomBytes(32)})});
  const verifier=nonce(),cookie=nonce(),slot='offline:approval:'+nonce();
  const issued=Date.now(),credentialDigest=digest(seeded.credential);
  const approval={installation,owner,account,epoch:record.epoch,origin,scope:'accounts',demo:true,
    ownerVerified:true,installationVerified:true,accountVerified:true,passkeyUV:true,runtimeQualified:true,
    inventory:'existing_attested',authorization:'approved_resume_once',credentialDigest,
    browserDigest:digest(cookie),appChallenge:null,approvalId:nonce(),issued,expires:issued+60000};
  assert.equal(await command(['SET',slot,JSON.stringify(approval),'NX','PX','60000']),'OK');
  // Redis fixture compatible CAS, never used on the hosted Preview users.
  const cas='if redis.call("GET",KEYS[1])~=ARGV[1] then return 0 end; redis.call("SET",KEYS[1],ARGV[2],"KEEPTTL");return 1';
  const guard=trustedAdmission({installation,mode:'resume',authority:{
    read:()=>command(['GET',slot]),compareAndSet:async(_id,old,next)=>
      await command(['EVAL',cas,1,slot,old,next])===1,
    loadExistingCredential:async id=>id===approval.approvalId?seeded.credential:null,
    verifyConnectionBinding:async()=>({...approval,appChallenge:digest(verifier)}),
  }});
  const {handle}=createProtectedResume({...guard,proof,clientId:'46509_offline',recovery:{
    inspect:async(...args)=>!!await admission.existingMobileAccess(...args),resume:delivery.resumeExisting}});
  const discovery=()=>handle(new Request(connect+'/readiness'));
  assert.equal((await discovery()).status,200);
  assert.equal((await handle(new Request(connect))).status,404);
  const redeem=createOwnerDataRedeem({enabled:true,delivery,authorizeSession:admission.activeMobileSession});
  return {
    init:{challenge:digest(verifier),cookie},
    async http({suffix,method,headers,body}){
      assert.ok(['','/options','/verify'].includes(suffix));
      const res=await handle(new Request(connect+suffix,{method,headers,body}));
      return {status:res.status,headers:Object.fromEntries(res.headers),body:await res.text()};
    },
    async accept(ticket){
      assert.equal((await discovery()).status,404);
      const take=verifier=>redeem(new Request(base+'data-redeem',{method:'POST',
        headers:{'content-type':'application/json'},body:JSON.stringify({ticket,verifier})}));
      assert.equal((await take(nonce())).status,404);
      const res=await take(verifier);
      assert.equal(res.status,200);
      const receipt=await res.json();
      assert.equal(receipt.permission,'read_only');
      assert.equal(receipt.accountId,String(account));
      assert.ok(digest(receipt.sessionToken)===credentialDigest);
      assert.equal((await take(verifier)).status,404);
      assert.equal(seeds,1);
      return true;
    },
  };
}
