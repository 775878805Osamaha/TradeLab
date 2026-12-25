// Private operator port. Never import into a web function or package.
// The authenticated execution environment (not caller input) owns the pins
// and the write-capable Redis credential. No command prints an invite.
import {createOwnerDataInvitations,createRedisOwnerInvitationStore}
  from '../preview-ctrader-host/read-data/owner-data-invitation.mjs';

import {createDurableOwnerAdmission}
  from '../preview-ctrader-host/read-data/durable-owner-admission.mjs';
import {createReadLeaseVault,createRedisVaultStore}
  from '../preview-ctrader-host/read-data/read-lease.mjs';

const origin='https://tradelab-ctrader-preview-ro.vercel.app';
const start=origin+'/auth/ctrader/preview34/data-start';
const opaque=/^[A-Za-z0-9_-]{43}$/;
const ownerPattern=/^[A-Za-z0-9_-]{1,100}$/;
const shaPattern=/^[a-f0-9]{40}$/;

export function createPrivateOwnerOperator({env=process.env,verifyRelease,fetcher=fetch,now=Date.now}={}){
  const configuredOwner=env.PREVIEW_CTRADER_OPERATOR_OWNER;
  const pinned=env.PREVIEW_CTRADER_OPERATOR_DEMO_ACCOUNT;
  const account=Number(pinned);
  const release=env.PREVIEW_CTRADER_OPERATOR_RELEASE_SHA;
  if(env.VERCEL_ENV!=='production'||env.PREVIEW_CTRADER_ENABLE_PRIVATE_OPERATOR!=='true'||
     env.PREVIEW_CTRADER_REGISTERED_APPLICATION_ID!=='46509'||
     env.PREVIEW_CTRADER_REGISTERED_CALLBACK!==origin+'/auth/ctrader/preview34/callback'||
     typeof configuredOwner!=='string'||!ownerPattern.test(configuredOwner)||
     !Number.isSafeInteger(account)||account<1||String(account)!==pinned||
     typeof release!=='string'||!shaPattern.test(release)||typeof verifyRelease!=='function')
    throw Error('private_owner_operator_not_configured');
  const authority=Object.freeze({});
  const store=createRedisOwnerInvitationStore({origin:env.KV_REST_API_URL,
    token:env.KV_REST_API_TOKEN,fetcher});
  const invitations=createOwnerDataInvitations({store,now,
    authorizeIssuer:async operator=>operator===authority?
      {owner:configuredOwner,account,demo:true,permission:'SCOPE_VIEW'}:null});
  return Object.freeze({
    // Invoking process must verify the release and signed app evidence itself
    // in a privileged execution context and deliver privately. A client never
    // supplies or overrides this verifier, its receipt or the account.
    async deliverInvitation({challenge,deliver,signal}={}){
      if(typeof challenge!=='string'||!opaque.test(challenge)||typeof deliver!=='function')
        throw Error('invalid_device_challenge');
      const deadline=AbortSignal.timeout(10000);
      const active=signal?AbortSignal.any([signal,deadline]):deadline;
      active.throwIfAborted();
      let proof;
      try{proof=await verifyRelease({release,origin,signal:active});}
      catch{throw Error('owner_release_verification_unavailable');}
      active.throwIfAborted();
      const checked=now(),age=checked-proof?.checkedUtcMs;
      if(proof?.release!==release||proof.origin!==origin||
         !Number.isSafeInteger(age)||age<0||age>300000||
         proof.protectedStage!==true||proof.hostedRedis!==true||
         proof.exactCallback!==true||proof.androidAppLinks!==true||
         proof.compatibleSignedBuild!==true)throw Error('owner_release_not_qualified');
      const grant=await invitations.issue(authority,{challenge},active);
      if(!grant)throw Error('owner_invitation_unavailable');
      try{
        active.throwIfAborted();
        const delivered=await deliver({url:start+'#invite='+grant.invite+'&challenge='+challenge,
          expiresUtcMs:grant.expiresUtcMs,signal:active});
        if(delivered!==true)throw Error('delivery_not_verified');
        active.throwIfAborted();
        return {delivered:true,expiresUtcMs:grant.expiresUtcMs};
      }catch{
        // Try to retire a link not known to be delivered; the independent
        // cleanup timeout remains available even when upstream cancelled.
        const revoked=await invitations.revoke(authority,{invite:grant.invite},AbortSignal.timeout(3000))
          .catch(()=>false);
        throw Error(revoked?'delivery_failed_invitation_retired':'delivery_unverified_until_expiry');
      }
    },
    revokeInvitation({invite,signal}={}){
      return invitations.revoke(authority,{invite},signal);
    },
  });
}

// Recovery is deliberately independent of deployment health: rollbacks and
// DNS failures must not prevent revoking the already-bound app credential.
// No broker operations or caller-selected account/session handles are wired.
export function createPrivateOwnerSessionRetirement({env=process.env,fetcher=fetch,now=Date.now}={}){
  const owner=env.PREVIEW_CTRADER_OPERATOR_OWNER;
  const pinned=env.PREVIEW_CTRADER_OPERATOR_DEMO_ACCOUNT,account=Number(pinned);
  if(env.VERCEL_ENV!=='production'||env.PREVIEW_CTRADER_ENABLE_PRIVATE_OPERATOR!=='true'||
     env.PREVIEW_CTRADER_REGISTERED_APPLICATION_ID!=='46509'||
     env.PREVIEW_CTRADER_REGISTERED_CALLBACK!==origin+'/auth/ctrader/preview34/callback'||
     typeof owner!=='string'||!ownerPattern.test(owner)||
     !Number.isSafeInteger(account)||account<1||String(account)!==pinned)
    throw Error('private_owner_retirement_not_configured');
  const key=name=>{
    const encoded=env['PREVIEW_CTRADER_OWNER_'+name+'_KEY_B64'];
    if(typeof encoded!=='string'||!(/^[A-Za-z0-9+/]{43}=$/).test(encoded))
      throw Error('private_owner_retirement_not_configured');
    const value=Buffer.from(encoded,'base64');
    if(value.toString('base64')!==encoded||value.equals(Buffer.alloc(32)))
      throw Error('private_owner_retirement_not_configured');
    return value;
  };
  const mobileKey=key('MOBILE'), vaultKey=key('VAULT');
  if(mobileKey.equals(vaultKey))throw Error('private_owner_retirement_not_configured');
  const redis={partition:'legacy',origin:env.KV_REST_API_URL,token:env.KV_REST_API_TOKEN,fetcher,now};
  const never=()=>{throw Error('retirement_has_no_broker_access');};
  const vault=createReadLeaseVault({key:vaultKey,store:createRedisVaultStore(redis),now,
    attest:never,refresh:never});
  const admission=createDurableOwnerAdmission({origin:redis.origin,redisToken:redis.token,now,fetcher,
    mobileKey,authorizeCallback:never,market:{exchangeAdmittedCode:never,
      assertSessionActive:vault.active,revokeSession:vault.revoke}});
  return async ({signal}={})=>{
    signal?.throwIfAborted();
    return {retired:await admission.retireOwnerBinding(owner,account,signal)};
  };
}
