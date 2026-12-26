// Private, disposable pre-readiness challenge. Possession of this nonce does
// not identify an app, qualify a release, admit an owner or grant data access.
import {createHash,randomBytes} from 'node:crypto';
import {identityPrefix} from './identity-stages.mjs';

const hash=x=>createHash('sha256').update(JSON.stringify(x)).digest('hex');
const opaque=x=>typeof x==='string'&&/^[A-Za-z0-9_-]{43}$/.test(x)&&
  Buffer.from(x,'base64url').toString('base64url')===x;
const lifetime=120000;

export function bootstrapChallenge({installation,sessionId,authorizationEpoch,command,now=Date.now}){
  if(![installation,sessionId,authorizationEpoch].every(opaque)||typeof command!=='function')
    throw Error('invalid_bootstrap_binding');
  // One issue per custody epoch, including across browser changes. Retain
  // the spent marker through the whole maximum lifetime of that epoch.
  const key=identityPrefix+'bootstrap:'+hash(['initial',installation,authorizationEpoch]);
  const digest=nonce=>hash([installation,authorizationEpoch,sessionId,nonce]);
  return Object.freeze({
    async issue(expires,signal){
      signal?.throwIfAborted();
      const start=now();
      if(!Number.isSafeInteger(expires)||expires<=start||expires>start+lifetime)return null;
      const nonce=randomBytes(32).toString('base64url');
      const row=JSON.stringify({digest:digest(nonce),expires});
      const ok=await command(['SET',key,row,'NX','PX',String(lifetime)],signal);
      signal?.throwIfAborted();
      return ok==='OK'&&now()<expires?Object.freeze({nonce,expires}):null;
    },
    async consume(ticket,signal){
      signal?.throwIfAborted();
      const {nonce,expires}=ticket??{};
      if(!opaque(nonce)||!Number.isSafeInteger(expires)||expires<=now()||expires>now()+lifetime)return false;
      const expected=JSON.stringify({digest:digest(nonce),expires});
      // Do not fetch the row. Only that exact original ticket can spend it.
      const ok=await command(['SET',key,'used','IFEQ',expected,'KEEPTTL'],signal);
      signal?.throwIfAborted();
      return ok==='OK'&&now()<expires;
    },
  });
}
