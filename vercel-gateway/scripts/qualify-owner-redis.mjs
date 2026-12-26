// Protected operator runner, never packaged as a Vercel HTTP route. Writes
// only randomly scoped short-lived fixture records to the configured Redis.
// No broker traffic and no actual owner credentials, account or market data.
import assert from 'node:assert/strict';
import {createHash,randomBytes,randomInt} from 'node:crypto';
import {resolve} from 'node:path';
import {pathToFileURL} from 'node:url';
import {composeOwnerDataBrowser} from '../preview-ctrader-host/read-data/durable-owner-admission.mjs';
import {createReadLeaseVault,createRedisVaultStore} from '../preview-ctrader-host/read-data/read-lease.mjs';

import {createPrivateOwnerSessionRetirement} from './owner-operator.mjs';

const nonce=()=>randomBytes(32).toString('base64url');
const origin='https://tradelab-ctrader-preview-ro.vercel.app';
const auth=origin+'/auth/ctrader/preview34';
const callback=auth+'/callback';
const asJson=(url,body,headers={})=>new Request(url,{method:'POST',
  headers:{...headers,'content-type':'application/json'},body:JSON.stringify(body)});

export async function qualifyOwnerRedis(env=process.env,{fetcher=fetch}={}){
  if(env.VERCEL_ENV!=='production'||env.PREVIEW_CTRADER_RUN_OWNER_REDIS_QA!=='true')
    throw Error('protected_redis_preflight_required');
  const redis={partition:'legacy',origin:env.KV_REST_API_URL,token:env.KV_REST_API_TOKEN,fetcher};
  // Unique fixture prefix and IDs. Every write or leftover failed-test
  // reservation is TTL-bounded; no flush, scan, or lookup by real identity.
  const owner='qa_'+nonce(),account=randomInt(1,2**40),code='qa_'+nonce();
  const operator=Object.freeze({});
  const verifier=nonce(),challenge=createHash('sha256').update(verifier).digest('base64url');
  const vaultKey=randomBytes(32),access='qa_'+nonce(),refresh='qa_'+nonce();
  let exchanged=0;
  const options={enabled:true,fetcher,origin:redis.origin,redisToken:redis.token,expectedOrigin:origin,
    mobileKey:randomBytes(32),handoffKey:randomBytes(32),browser:{clientId:'46509_fixture',key:randomBytes(32)},
    async authorizeInvitationIssuer(context){
      return context===operator?{owner,account,demo:true,permission:'SCOPE_VIEW'}:null;
    }};
  function worker(){
    const vault=createReadLeaseVault({key:vaultKey,store:createRedisVaultStore(redis),lifeMs:90000,
      attest:async value=>{
        assert.equal(value,access);
        return {permissionScope:'SCOPE_VIEW',accounts:[{accountId:String(account),isLive:false}]};
      }});
    return composeOwnerDataBrowser({...options,market:{
      async exchangeAdmittedCode(grant){
        assert.deepEqual(grant,{code,redirectUri:callback,scope:'accounts',accountId:String(account)});
        exchanged++;
        return await vault.admit({accountId:String(account),grant:{access,refresh,until:Date.now()+180000}});
      },
      assertSessionActive:vault.active,revokeSession:vault.revoke,
      async symbols(lease){
        return vault.use(lease,({access:value,accountId})=>{
          assert.equal(value,access);
          assert.equal(accountId,String(account));
          return [{id:19,name:'QA.fixture'}];
        });
      },
      stream(){throw Error('broker_network_not_permitted');},
      details(){throw Error('broker_network_not_permitted');},
    }});
  }
  const a=worker(),b=worker();
  let issued;
  try{
    assert.equal(await a.issueOwnerInvitation({}, {challenge}),null);
    issued=await a.issueOwnerInvitation(operator,{challenge});
    assert.ok(issued);
    const start=(runtime,proof)=>runtime.startRequest(asJson(auth+'/data-start',
      {invite:issued.invite,challenge:proof},{origin,'sec-fetch-site':'same-origin'}));
    assert.equal((await start(b,nonce())).status,404);
    const starts=await Promise.all([start(a,challenge),start(b,challenge)]);
    assert.deepEqual(starts.map(result=>result.status).sort(),[200,404]);
    const started=starts.find(result=>result.status===200);
    const providerUrl=new URL((await started.json()).location);
    assert.equal(providerUrl.searchParams.get('scope'),'accounts');
    assert.equal(providerUrl.searchParams.get('redirect_uri'),callback);
    const callbackRequest=(state)=>new Request(callback+'?'+new URLSearchParams({state,code}),
      {headers:{cookie:started.headers.get('set-cookie').split(';')[0]}});
    assert.equal((await b.callbackRequest(callbackRequest(nonce()))).status,404);
    const state=providerUrl.searchParams.get('state');
    const callbacks=await Promise.all([a.callbackRequest(callbackRequest(state)),b.callbackRequest(callbackRequest(state))]);
    assert.deepEqual(callbacks.map(result=>result.status).sort(),[303,404]);
    assert.equal(exchanged,1);
    const result=callbacks.find(value=>value.status===303);
    const ticket=new URL(result.headers.get('location')).hash.slice('#data_ticket='.length);
    const redeem=(runtime,proof)=>runtime.redeemRequest(asJson(auth+'/data-redeem',{ticket,verifier:proof}));
    assert.equal((await redeem(b,nonce())).status,404);
    const redeemed=await Promise.all([redeem(a,verifier),redeem(b,verifier)]);
    assert.deepEqual(redeemed.map(value=>value.status).sort(),[200,404]);
    const session=await redeemed.find(value=>value.status===200).json();
    assert.equal(session.permission,'read_only');
    assert.equal(session.accountId,String(account));
    const catalog=(runtime)=>runtime.symbolsRequest(new Request(origin+'/v1/owner-read/symbols',
      {headers:{authorization:'Bearer '+session.sessionToken}}));
    assert.deepEqual(await (await catalog(b)).json(),{symbols:[{id:19,name:'QA.fixture'}]});
    assert.equal(await b.retireOwnerSession({},undefined),false);
    const retirer=createPrivateOwnerSessionRetirement({fetcher,env:{...env,
      PREVIEW_CTRADER_ENABLE_PRIVATE_OPERATOR:'true',PREVIEW_CTRADER_REGISTERED_APPLICATION_ID:'46509',
      PREVIEW_CTRADER_REGISTERED_CALLBACK:callback,PREVIEW_CTRADER_OPERATOR_OWNER:owner,
      PREVIEW_CTRADER_OPERATOR_DEMO_ACCOUNT:String(account),
      PREVIEW_CTRADER_OWNER_MOBILE_KEY_B64:options.mobileKey.toString('base64'),
      PREVIEW_CTRADER_OWNER_VAULT_KEY_B64:vaultKey.toString('base64')}});
    const retired=await Promise.all([retirer({owner:'ignored',account:account+1}),retirer()]);
    assert.deepEqual(retired.map(r=>r.retired).sort(),[false,true]);
    assert.equal((await catalog(a)).status,404);
    return {redis:fetcher===fetch?'configured-upstash':'local-test-transport',independentWorkers:2,providerNetworkRequests:0,
      singleUseInvitation:true,singleUseCallback:true,singleUseHandoff:true,
      crossWorkerReadAndRevocation:true};
  }finally{
    if(issued)await a.revokeOwnerInvitation(operator,{invite:issued.invite}).catch(()=>false);
    await a.retireOwnerSession(operator).catch(()=>false);
  }
}
if(process.argv[1]&&pathToFileURL(resolve(process.argv[1])).href===import.meta.url){
  try{console.log(JSON.stringify(await qualifyOwnerRedis()));}
  catch{console.error('owner Redis qualification did not pass');process.exitCode=1;}
}
