// Private operator tooling. Never import the backup functions into HTTP routes.
import {randomBytes,publicEncrypt,privateDecrypt,constants,createHash,createPublicKey} from 'node:crypto';
import {createReadLeaseVault,createRedisVaultStore} from '../preview-ctrader-host/read-data/read-lease.mjs';

const label=Buffer.from('tradelab-ctrader-preview-ro/ep39-preview-b/v1');
const options=key=>({key,padding:constants.RSA_PKCS1_OAEP_PADDING,oaepHash:'sha256',oaepLabel:label});
const digest=b=>createHash('sha256').update(b).digest('hex');
const valid=key=>Buffer.isBuffer(key)&&key.length===32&&!key.equals(Buffer.alloc(32));
export const name='TL_EP39_PREVIEW_B_VAULT_KEY_B64';

// Only create through a private operator with independently verified recovery
// material. Must persist backup before create-only target provisioning.
export async function provision({inventory,recipient,pinnedFingerprint,saveExclusive,createExclusive}){
  if(await inventory()!=='checked_no_recoverable_lease')throw Error('inventory_required');
  if(recipient?.type!=='public'||recipient.asymmetricKeyType!=='rsa'||
    recipient.asymmetricKeyDetails.modulusLength<3072||
    digest(recipient.export({type:'spki',format:'der'}))!==pinnedFingerprint)
    throw Error('recovery_recipient_required');
  const key=randomBytes(32);
  try{
    const backup={v:1,recipient:pinnedFingerprint,check:digest(key),
      wrapped:publicEncrypt(options(recipient),key).toString('base64')};
    if(await saveExclusive(backup)!==true)throw Error('backup_required');
    if(await createExclusive(name,key)!==true)throw Error('creation_denied');
    return true;
  }finally{key.fill(0);}
}
export function restore(backup,privateKey,expectedCheck){
  if(backup?.v!==1||backup.check!==expectedCheck||
    digest(createPublicKey(privateKey).export({type:'spki',format:'der'}))!==backup.recipient)
    throw Error('backup_identity');
  const key=privateDecrypt(options(privateKey),Buffer.from(backup.wrapped,'base64'));
  if(!valid(key)||digest(key)!==expectedCheck){key.fill(0);throw Error('backup_integrity');}
  return key;
}
export function previewVault(env,{attest,refresh,fetcher=fetch,now=Date.now}){
  if(env.VERCEL_ENV!=='preview'||env.VERCEL_PROJECT_ID!=='prj_5IwFEeLP9unCEBYWaKXcFvaGfbgm'||
     !env.TL_EP39_PREVIEW_B_REDIS_URL||!env.TL_EP39_PREVIEW_B_REDIS_TOKEN||
     env.TL_EP39_PREVIEW_B_REDIS_TOKEN===env.KV_REST_API_TOKEN||
     env.TL_EP39_PREVIEW_B_REDIS_TOKEN===env.KV_REST_API_READ_ONLY_TOKEN||
     (env.TL_EP39_PREVIEW_B_REDIS_URL===env.KV_REST_API_URL&&
      env.TL_EP39_PREVIEW_B_STORAGE!=='shared-restricted')||
     typeof env[name]!=='string'||env[name]===env.PREVIEW_CTRADER_OWNER_VAULT_KEY_B64)
    throw Error('preview_only');
  const key=Buffer.from(env[name],'base64');
  try{
    if(!valid(key)||key.toString('base64')!==env[name])throw Error('invalid_key');
    const store=createRedisVaultStore({origin:env.TL_EP39_PREVIEW_B_REDIS_URL,
      token:env.TL_EP39_PREVIEW_B_REDIS_TOKEN,partition:'ep39-preview-b',fetcher,now});
    return createReadLeaseVault({key,store,attest,refresh,now});
  }finally{key.fill(0);}
}
