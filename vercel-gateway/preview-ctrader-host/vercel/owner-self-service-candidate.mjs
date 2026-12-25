// Candidate factory only; the public Vercel pack does not import/mount it.
// The caller must supply deployment qualification and existing protected
// browser admission. No environment string or request header grants access.
import {createOwnerDeploymentHandler} from './owner-entry.mjs';
import {createOwnerDeploymentRuntime} from './owner-runtime.mjs';
import {createOwnerPasskeyProof} from '../read-data/owner-passkey-proof.mjs';
import {createRedisOwnerPasskeyStore} from '../read-data/owner-passkey-redis.mjs';
import {createProtectedOwnerConnect} from '../read-data/owner-connect-page.mjs';

export function createOwnerSelfServiceCandidate({
  env=process.env,installation,isQualified,authorizeBrowser,reserveNewAuthorization,now=Date.now,
}={}){
  if(typeof reserveNewAuthorization!=='function'||typeof isQualified!=='function'||typeof authorizeBrowser!=='function'||
    typeof installation!=='string'||!(/^[A-Za-z0-9_-]{43}$/).test(installation))
    throw Error('owner_connect_host_admission_required');
  return createOwnerDeploymentHandler({env,now,allowOwnerConnect:true,
    loadRuntime:deployment=>createOwnerDeploymentRuntime(deployment,{
      configureOwnerConnect({clientId,redis}){
        const proof=createOwnerPasskeyProof({now,
          store:createRedisOwnerPasskeyStore({...redis,installation})});
        return {proof,factory:flow=>createProtectedOwnerConnect({
          clientId,flow:guardNewAuthorization(flow,installation,reserveNewAuthorization),proof,isQualified,authorizeBrowser,
        }).handle};
      },
    }),
  });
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
