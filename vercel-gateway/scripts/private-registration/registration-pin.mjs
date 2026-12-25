// Same digest across cold requests. Within one request refuse any drift
// between the authority checks before and after WebAuthn verification.
import {createHash} from 'node:crypto';
export function registrationPin(scope){
  if(typeof scope!=='string'||!/^[a-f0-9]{64}$/.test(scope))throw Error('invalid_registration_scope');
  let first;
  return version=>{
    if(typeof version!=='string'||!/^[A-Za-z0-9_-]{43}$/.test(version)||
       Buffer.from(version,'base64url').toString('base64url')!==version)return null;
    const digest=createHash('sha256').update('stage-v1\0'+scope+'\0'+version).digest('hex');
    first??=digest;
    return first===digest?first:null;
  };
}
