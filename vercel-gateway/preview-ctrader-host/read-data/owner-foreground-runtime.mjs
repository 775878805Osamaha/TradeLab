import {createForegroundTicketPorts} from './foreground-read-tickets.mjs';
import {createForegroundHttp} from './foreground-http.mjs';
import {createForegroundVercelServer} from './foreground-vercel.mjs';

// Owner identity and active account binding are two different server-side
// authorities. The verified mobile credential never carries provider tokens.
export function composeOwnerForegroundRuntime({enabled=false,verifyMobileOwner,findOwnerBinding,
  market,store,expectedOrigin,now=Date.now}={}){
  if(!enabled)return {server:createForegroundVercelServer({enabled:false,expectedOrigin})};
  if(typeof verifyMobileOwner!=='function'||typeof findOwnerBinding!=='function'||
     typeof market?.assertSessionActive!=='function'||typeof market?.details!=='function')
    throw Error('qualified_owner_runtime_required');
  const same=(b,owner,account)=>{
    return b?.owner===owner&&b.account===account&&b.demo===true&&b.scope==='SCOPE_VIEW'&&
      Number.isSafeInteger(b.expires)&&b.expires>now();
  };
  const ports=createForegroundTicketPorts({store,now,
    verifyOwner:async ({ownerSession,account,symbol,signal})=>{
      const owner=await verifyMobileOwner(ownerSession,signal,account);
      if(typeof owner!=='string'||!/^[A-Za-z0-9_-]{1,100}$/.test(owner))return null;
      const b=await findOwnerBinding(owner,account,signal);
      if(!same(b,owner,account))return null;
      await market.assertSessionActive(b.lease);
      const details=await market.details(b.lease,symbol);
      signal?.throwIfAborted();
      if(Number(details?.symbolId)!==symbol)return null;
      return {owner,account,symbol,lease:b.lease,scope:b.scope,demo:b.demo,expires:b.expires};
    },
    verifyBinding:async (r,signal)=>{
      const b=await findOwnerBinding(r.owner,r.account,signal);
      if(!same(b,r.owner,r.account)||b.lease!==r.lease)return false;
      await market.assertSessionActive(r.lease);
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
