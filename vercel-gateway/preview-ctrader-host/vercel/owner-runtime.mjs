// Executed only on the exact dedicated deployment. Server-side operator
// actions are not addressable here; only a paired app may retire its own session.
import {createReadOnlyCTraderData} from '../read-data/broker-data.mjs';
import {createRedisVaultStore} from '../read-data/read-lease.mjs';
import {createOwnerDataInvitations,createRedisOwnerInvitationStore} from '../read-data/owner-data-invitation.mjs';
import {composeOwnerDataBrowser} from '../read-data/durable-owner-admission.mjs';
import {CTraderGateway} from '../../ctrader.mjs';

const origin='https://tradelab-ctrader-preview-ro.vercel.app';
const callback=origin+'/auth/ctrader/preview34/callback';
const requiredKeyNames=['CALLBACK','MOBILE','HANDOFF','VAULT'];
export function createOwnerDeploymentRuntime(env=process.env,{configureOwnerConnect,existingAccessOnly=false}={}){
  if(env.VERCEL_ENV!=='production'||env.PREVIEW_CTRADER_OWNER_DATA_ENABLED!=='true'||
     env.PREVIEW_CTRADER_ORIGIN!==origin||env.PREVIEW_CTRADER_REGISTERED_CALLBACK!==callback||
     env.PREVIEW_CTRADER_REGISTERED_APPLICATION_ID!=='46509'||
     env.PREVIEW_CTRADER_STAGE_LINKS_SIGNER_VERIFIED!=='true')return null;
  const keys=Object.fromEntries(requiredKeyNames.map(name=>{
    const encoded=env['PREVIEW_CTRADER_OWNER_'+name+'_KEY_B64'];
    if(typeof encoded!=='string'||!(/^[A-Za-z0-9+/]{43}=$/).test(encoded))throw Error('owner_config');
    const key=Buffer.from(encoded,'base64');
    if(key.length!==32||key.toString('base64')!==encoded||key.equals(Buffer.alloc(32)))throw Error('owner_config');
    return [name,key];
  }));
  if(new Set(Object.values(keys).map(key=>key.toString('base64'))).size!==requiredKeyNames.length)
    throw Error('owner_config');
  const clientId=env.PREVIEW_CTRADER_CLIENT_ID,clientSecret=env.PREVIEW_CTRADER_CLIENT_SECRET;
  if(!/^46509_[A-Za-z0-9_-]{1,120}$/.test(clientId??''))throw Error('owner_config');
  if(Object.keys(env).some(k=>k.startsWith('TL_EP39_PREVIEW_B_')))throw Error('mixed_storage');
  const redis={partition:'legacy',origin:env.KV_REST_API_URL,token:env.KV_REST_API_TOKEN};
  const store=createRedisVaultStore(redis);
  const gate=new CTraderGateway(clientId,clientSecret);
  const market=createReadOnlyCTraderData({vaultKey:keys.VAULT,store,clientId,clientSecret,existingAccessOnly,
    demoOnlyGateway:{channel(live){if(live!==false)throw Error('demo_only');return gate.channel(false);}}});
  const invitation=createOwnerDataInvitations({store:createRedisOwnerInvitationStore(redis),
    authorizeIssuer:async()=>null});
  // Only a separately reviewed host adapter can add browser admission.
  // The shipped default cannot promote the staging path via env flags alone.
  const connect=configureOwnerConnect?.({clientId,redis})??null;
  if(configureOwnerConnect&&(!connect?.proof||typeof connect?.factory!=='function'))
    throw Error('owner_connect_admission_required');
  return composeOwnerDataBrowser({enabled:true,expectedOrigin:origin,market,origin:redis.origin,
    redisToken:redis.token,mobileKey:keys.MOBILE,handoffKey:keys.HANDOFF,
    ...(connect?{ownerConnectFactory:connect.factory}:{}),
    browser:{clientId,key:keys.CALLBACK,consumeOwnerInvitation:invitation.consume,
      ...(connect?{passkeyAuthority:connect.proof}:{})}});
}
