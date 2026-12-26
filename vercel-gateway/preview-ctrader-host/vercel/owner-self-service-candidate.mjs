// Candidate factory only; the public Vercel pack does not import/mount it.
// The caller must supply deployment qualification and existing protected
// browser admission. No environment string or request header grants access.
import {createOwnerDeploymentHandler} from './owner-entry.mjs';
import {createOwnerDeploymentRuntime} from './owner-runtime.mjs';
import {createOwnerPasskeyProof} from '../read-data/owner-passkey-proof.mjs';
import {createRedisOwnerPasskeyStore} from '../read-data/owner-passkey-redis.mjs';
import {createProtectedOwnerConnect} from '../read-data/owner-connect-page.mjs';

export function createOwnerSelfServiceCandidate({
  env=process.env,installation,isQualified,authorizeBrowser,reserveNewAuthorization,resumeOnly=false,reserveExisting,now=Date.now,
}={}){
  if(typeof resumeOnly!=='boolean'||(resumeOnly?
    (typeof reserveExisting!=='function'||reserveNewAuthorization!==undefined):
    (typeof reserveNewAuthorization!=='function'||reserveExisting!==undefined))||typeof isQualified!=='function'||typeof authorizeBrowser!=='function'||
    typeof installation!=='string'||!(/^[A-Za-z0-9_-]{43}$/).test(installation))
    throw Error('owner_connect_host_admission_required');
  const dispatch=createOwnerDeploymentHandler({env,now,allowOwnerConnect:true,
    loadRuntime:deployment=>createOwnerDeploymentRuntime(deployment,{
      existingAccessOnly:resumeOnly,
      configureOwnerConnect({clientId,redis}){
        const proof=createOwnerPasskeyProof({now,
          store:createRedisOwnerPasskeyStore({...redis,installation})});
        if(resumeOnly)return {proof,factory:(_flow,recovery)=>createProtectedResume({
          clientId,installation,proof,isQualified,authorizeBrowser,reserveExisting,now,recovery,
        }).handle};
        return {proof,factory:flow=>createProtectedOwnerConnect({
          clientId,flow:guardNewAuthorization(flow,installation,reserveNewAuthorization),proof,isQualified,authorizeBrowser,
        }).handle};
      },
    }),
  });
  if(!resumeOnly)return dispatch;
  // Never route an old invitation or a fresh OAuth callback into resume mode.
  return (req,res)=>{
    const path=(req.url??'').split('?')[0];
    if(['/auth/ctrader/preview34/callback','/auth/ctrader/preview34/data-start'].includes(path)){
      res.writeHead(404,{'Cache-Control':'no-store'});res.end();return;
    }
    return dispatch(req,res);
  };
}

export function createProtectedResume({clientId,installation,proof,isQualified,
    authorizeBrowser,reserveExisting,now=Date.now,recovery}){
  if([proof?.consumeProof,proof?.revalidateBinding,reserveExisting,
      recovery?.resume,recovery?.inspect,isQualified].some(f=>typeof f!=='function'))
    throw Error('owner_resume_not_qualified');
  // Reuse only the broker preflight within one request. Browser authorization
  // and the mutable approval record are read again on every admission check.
  const checked=new WeakMap();
  const qualify=signal=>isQualified(signal,async (value,owner,account)=>{
    const prior=checked.get(signal);
    if(prior)return prior.value===value&&prior.owner===owner&&prior.account===account;
    if(await recovery.inspect(value,owner,account,signal)!==true)return false;
    checked.set(signal,{value,owner,account});
    return true;
  });
  const flow={async issueFromPasskey(verified,signal){
    const claim=await proof.consumeProof(verified,signal);
    if(!claim||claim.appChallenge!==verified.appChallenge||!await qualify(signal))return null;
    const session=await reserveExisting(installation,signal,claim);
    if(!session||!Number.isSafeInteger(session.expires)||session.expires<=now()||
       !await proof.revalidateBinding(claim,signal))return null;
    const result=await recovery.resume({credential:session.credential,owner:claim.owner,
      account:claim.account,appChallenge:claim.appChallenge,notAfter:session.expires},signal);
    if(!result||!await proof.revalidateBinding(claim,signal)||session.expires<=now())return null;
    signal.throwIfAborted();
    return result;
  }};
  return createProtectedOwnerConnect({clientId,flow,proof,authorizeBrowser,
    isQualified:qualify,resumeOnly:true,now});
}

// The host must atomically consume a separate operator approval and reject
// reusable, pending or unresolved sessions for this installation.
export function guardNewAuthorization(flow,installation,reserve){
  return Object.freeze({async issueFromPasskey(proof,signal){
    try{
      signal?.throwIfAborted();
      const decision=await reserve(installation,signal,proof);
      if(decision!=='approved_new_once')return null;
      signal?.throwIfAborted();
      return await flow.issueFromPasskey(proof,signal);
    }catch{return null;}
  }});
}
