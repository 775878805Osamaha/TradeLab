// Private ports for initialAdmission only. No owner verifier, custody,
// OAuth or public route. Never construct the Production runtime in Preview.
import {createReadLeaseVault,createRedisVaultStore} from '../../preview-ctrader-host/read-data/read-lease.mjs';
import {previewStorage} from '../../preview-ctrader-host/vercel/preview-storage.mjs';
import {identityCommand,identityPrefix} from './identity-stages.mjs';

const fields=new Set(['STORAGE','REDIS_URL','REDIS_TOKEN','IDENTITY_TOKEN','VAULT_KEY_B64']
  .map(k=>'TL_EP39_PREVIEW_B_'+k));
const fail=()=>{throw Error('preview_registration_unavailable');};
const short=x=>typeof x==='string'&&x.length>0&&Buffer.byteLength(x)<=5500;

export function previewRegistrationPorts(env,{attest,fetcher=fetch,now=Date.now}={}){
  if(!env||typeof attest!=='function'||Object.keys(env).some(k=>
    /^(KV_|UPSTASH_|REDIS_|PREVIEW_CTRADER_|CTRADER_|TL_EP39_)/.test(k)&&!fields.has(k)))fail();
  const binding=previewStorage(env),send=identityCommand(env,fetcher);
  const encoded=env.TL_EP39_PREVIEW_B_VAULT_KEY_B64;
  if(typeof encoded!=='string'||!/^[A-Za-z0-9+/]{43}=$/.test(encoded)||
     encoded===binding.token||encoded===env.TL_EP39_PREVIEW_B_IDENTITY_TOKEN)fail();
  const key=Buffer.from(encoded,'base64');
  try{
    if(key.length!==32||key.equals(Buffer.alloc(32))||key.toString('base64')!==encoded)fail();
    const {read}=createRedisVaultStore({...binding,fetcher,now});
    const {inspectStored,verifiedAccessWindow}=createReadLeaseVault({
      key,store:{read},attest,now,existingAccessOnly:true});
    // Allow only create-once expiring rows and exact consume-without-extension.
    async function stageCommand(args,signal){
      if(!Array.isArray(args))fail();
      const [op,k,value,mode,param,last]=args;
      if(typeof k!=='string'||!k.startsWith(identityPrefix)||
         !/^(?:bootstrap:|stage:[a-f0-9]{64}:)[a-f0-9]{64}$/.test(k.slice(identityPrefix.length)))fail();
      const read=op==='GET'&&args.length===2;
      const create=mode==='NX'&&short(value)&&value!=='used'&&param==='PX'&&
        typeof last==='string'&&/^[1-9][0-9]{0,5}$/.test(last)&&Number(last)<=120000;
      const spend=mode==='IFEQ'&&value==='used'&&short(param)&&param!=='used'&&last==='KEEPTTL';
      if(!read&&!(op==='SET'&&args.length===6&&(create||spend)))fail();
      signal?.throwIfAborted();
      return send(args,signal);
    }
    return Object.freeze({market:Object.freeze({inspectStored,verifiedAccessWindow}),stageCommand});
  }finally{key.fill(0);}
}
