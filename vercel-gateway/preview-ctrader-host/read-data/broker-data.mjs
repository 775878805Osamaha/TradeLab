import {createReadLeaseVault,requestRefresh} from './read-lease.mjs';
import {createDemoMarketReader} from './read-market.mjs';

const callback='https://tradelab-ctrader-preview-ro.vercel.app/auth/ctrader/preview34/callback';

export function createReadOnlyCTraderData({vaultKey,store,demoOnlyGateway,clientId,clientSecret,fetcher=fetch,now=Date.now,confirmedCalendarThrough,existingAccessOnly=false}) {
  if(!demoOnlyGateway||typeof demoOnlyGateway.channel!=='function'||
     typeof clientId!=='string'||!/^[A-Za-z0-9_-]{1,128}$/.test(clientId)||
     typeof clientSecret!=='string'||!clientSecret||clientSecret.length>1024||/\s/.test(clientSecret))
    throw Error('data_config');
  const demo=demoOnlyGateway.channel(false);
  const attest=async access=>{
    const info=await demo.request(2149,{accessToken:access});
    if(!Array.isArray(info?.ctidTraderAccount))throw Error('view_only_not_attested');
    return {permissionScope:info.permissionScope,
      accounts:info.ctidTraderAccount.map(a=>({isLive:a.isLive,accountId:String(a.ctidTraderAccountId)}))};
  };
  const vault=createReadLeaseVault({key:vaultKey,store,attest,now,existingAccessOnly,
    refresh:refresh=>requestRefresh({clientId,clientSecret,refresh,fetcher,now})});
  const market=createDemoMarketReader({vault,demoChannel:demo,now,confirmedCalendarThrough});
  return {
    // Host must call only after exact callback+state and durable one-use code
    // admission. There is intentionally no HTTP route in this module.
    async exchangeAdmittedCode({code,redirectUri,scope,accountId}) {
      if(existingAccessOnly)throw Error('existing_access_only');
      if(scope!=='accounts'||redirectUri!==callback||
         typeof code!=='string'||code.length>2048||!/^[!-~]+$/.test(code))throw Error('code_rejected');
      const url=new URL('https://openapi.ctrader.com/apps/token');
      url.search=new URLSearchParams({grant_type:'authorization_code',code,redirect_uri:callback,
        client_id:clientId,client_secret:clientSecret});
      let out;
      try{
        const r=await fetcher(url,{headers:{Accept:'application/json'},redirect:'error',cache:'no-store',
          signal:AbortSignal.timeout(6500)});
        if(!r.ok)throw Error('error');
        out=await r.json();
        if(out?.errorCode||!Number.isSafeInteger(Number(out.expiresIn)))throw Error('error');
      }catch{throw Error('code_exchange_failed');}
      return vault.admit({accountId,grant:{access:out.accessToken,refresh:out.refreshToken,
        until:now()+Number(out.expiresIn)*1000}});
    },
    inspectExistingSession:vault.inspectExisting,
    verifiedAccessUntil:vault.verifiedAccessUntil,
    verifiedAccessWindow:vault.verifiedAccessWindow,
    assertSessionActive:vault.active,
    revokeSession:vault.revoke,
    ...market,
  };
}
