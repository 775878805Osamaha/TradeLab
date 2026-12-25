// Private control plane only. No HTTP export, default verifier or environment
// flag can supply evidence. The installation verifier must check a fresh
// challenge outside the ordinary EP39 PKCE flow. EP39 cannot attest it itself.
import {createHash} from 'node:crypto';
import {bootstrapChallenge} from './bootstrap-challenge.mjs';
import {protectedRegistration} from './protected-registration.mjs';
import {privatePasskeyAuthority} from '../owner-passkey-enroll.mjs';
import {ownerPasskeyOrigin as origin} from '../../preview-ctrader-host/read-data/owner-passkey-proof.mjs';

const build=Object.freeze({
  packageName:'com.tradelab.integratedpreview.ctrader',versionCode:592001,
  source:'b80486f9cf147aefc411a05a4ff90e6ac213d627',
  signer:'7C:BC:A4:27:E3:0F:20:9D:05:BD:20:D1:B1:FF:A5:AB:47:5C:2F:CF:68:66:59:6E:B4:40:E2:11:0A:9D:44:68',
});
const opaque=x=>typeof x==='string'&&/^[A-Za-z0-9_-]{43}$/.test(x);
const matches=(a,b)=>Object.keys(a).every(k=>a[k]===b?.[k]);

// Inputs come from trusted configuration and independent services, never
// from a request body. Private custody holds the owner-wide reservation
// for the epoch until final atomic installation or authorized retirement.
export function initialAdmission({authority,sessionId,leaseId,stageCommand,store,custody,
  authenticateOwner,verifyInstallation,market,now=Date.now}){
  const a=privatePasskeyAuthority(authority);
  if(a?.release!==build.source||!opaque(leaseId)||[authenticateOwner,verifyInstallation,custody?.registrationReservation,
      market?.verifiedAccessWindow,custody?.registrationAuthority,store?.installInitial]
      .some(f=>typeof f!=='function'))throw Error('initial_admission_config');
  Object.freeze(a);
  const browserDigest=createHash('sha256').update(sessionId,'ascii').digest('base64url');
  const challenge=bootstrapChallenge({...a,sessionId,command:stageCommand,now});
  const fresh=expires=>Number.isSafeInteger(expires)&&expires>now()&&expires<=now()+120000;
  async function owner(request,signal){
    signal?.throwIfAborted();
    const subject=await authenticateOwner(request,signal);
    if(!subject?.operator||subject.sessionId!==sessionId||subject.origin!==origin||
       subject.owner!==a.owner||subject.intent!=='first_enrollment'||!fresh(subject.expires))return null;
    const reservation=await custody.registrationReservation(subject.operator,signal);
    if(reservation?.state!=='initial_reserved'||!matches(a,reservation)||
       reservation.browserDigest!==browserDigest||!fresh(reservation.expires))return null;
    signal?.throwIfAborted();
    const expires=Math.min(subject.expires,reservation.expires);
    return fresh(expires)?{operator:subject.operator,expires}:null;
  }
  return Object.freeze({
    async issue(request,signal){
      try{
        const subject=await owner(request,signal);
        return subject?await challenge.issue(subject.expires,signal):null;
      }catch{return null;}
    },
    // Trusted host retains the ticket and verified device binding. Each
    // invocation can reconstruct this handler without process-local sessions.
    registration({nonce,expires},appChallenge){
      if(!opaque(nonce)||!opaque(appChallenge)||nonce===appChallenge||appChallenge===sessionId)
        throw Error('invalid_installation_binding');
      const expected=Object.freeze({...build,origin,nonce,browserDigest,appChallenge,
        installation:a.installation,authorizationEpoch:a.authorizationEpoch});
      return protectedRegistration({authority:a,sessionId,appChallenge,stageCommand,store,custody,now,
        acceptBegin:signal=>challenge.consume({nonce,expires},signal),
        async authenticate(request,signal){
          if(!fresh(expires))return null;
          const subject=await owner(request,signal);
          if(!subject)return null;
          const receipt=await verifyInstallation(expected,signal);
          if(!matches(expected,receipt)||!fresh(receipt.expires))return null;
          signal?.throwIfAborted();
          const limit=Math.min(expires,subject.expires,receipt.expires);
          if(!fresh(limit))return null;
          const window=await market.verifiedAccessWindow(leaseId,String(a.account),signal);
          if(!opaque(window?.version)||!Number.isSafeInteger(window.expires))return null;
          const until=Math.min(limit,window.expires);
          if(!fresh(until))return null;
          signal?.throwIfAborted();
          return {...a,sessionId,appChallenge,operator:subject.operator,expires:until,leaseVersion:window.version,
            ownerVerified:true,installationVerified:true,demoVerified:true};
        },
      });
    },
  });
}
