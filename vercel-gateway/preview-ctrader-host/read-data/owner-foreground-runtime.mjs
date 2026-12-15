import {createForegroundTicketPorts} from './foreground-read-tickets.mjs';
import {createForegroundHttp} from './foreground-http.mjs';
import {createForegroundVercelServer} from './foreground-vercel.mjs';

// Owner identity and active account binding are two different server-side
// authorities. The verified mobile credential never carries provider tokens.
export function composeOwnerForegroundRuntime({enabled=false,verifyMobileBinding,findOwnerBinding,
  market,store,expectedOrigin,now=Date.now}={}){
  if(!enabled)return {server:createForegroundVercelServer({enabled:false,expectedOrigin})};
  if(typeof verifyMobileBinding!=='function'||typeof findOwnerBinding!=='function'||
     typeof market?.assertSessionActive!=='function'||typeof market?.details!=='function')
    throw Error('qualified_owner_runtime_required');
  const same=(b,owner,account)=>{
    return b?.owner===owner&&b.account===account&&b.demo===true&&b.scope==='SCOPE_VIEW'&&
      Number.isSafeInteger(b.expires)&&b.expires>now();
  };
  const ports=createForegroundTicketPorts({store,now,
    verifyOwner:async ({ownerSession,account,symbol,signal})=>{
      const authenticated=await verifyMobileBinding(ownerSession,signal,account);
      const owner=authenticated?.owner;
      if(typeof owner!=='string'||!/^[A-Za-z0-9_-]{1,100}$/.test(owner)||
         !same(authenticated,owner,account))return null;
      const b=await findOwnerBinding(owner,account,signal);
      // A retired credential never adopts a replacement grant for the same
      // owner/account during the gap between the two authority reads.
      if(!same(b,owner,account)||b.lease!==authenticated.lease||b.expires!==authenticated.expires)return null;
      signal?.throwIfAborted();
      await market.assertSessionActive(b.lease,signal);
      signal?.throwIfAborted();
      const details=await market.details(b.lease,symbol,signal);
      signal?.throwIfAborted();
      if(Number(details?.symbolId)!==symbol)return null;
      return {owner,account,symbol,lease:b.lease,scope:b.scope,demo:b.demo,expires:b.expires};
    },
    verifyBinding:async (r,signal)=>{
      const b=await findOwnerBinding(r.owner,r.account,signal);
      if(!same(b,r.owner,r.account)||b.lease!==r.lease)return false;
      await market.assertSessionActive(r.lease,signal);
      signal?.throwIfAborted();
      return true;
    },
  });
  return {server:createForegroundVercelServer({enabled:true,authorize:ports.authorize,
    issueTicket:ports.issue,market,expectedOrigin}),...createForegroundHttp({ports,market,now})};
}
export function createOwnerForegroundRuntime(options){
  return composeOwnerForegroundRuntime(options).server;
}
