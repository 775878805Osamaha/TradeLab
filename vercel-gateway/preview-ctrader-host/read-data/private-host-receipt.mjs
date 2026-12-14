// Narrow cross-cloud proof of local history storage. Not an authorization grant.
import {createHmac,timingSafeEqual} from 'node:crypto';
const TTL=45000;
const recordKey='tl-preview:history-host-receipt:v1';
const encoding=/^[A-Za-z0-9_-]{24,96}$/;
export function privateHostReceipts({origin,token,key,instance,fetcher=fetch,now=Date.now}){
  const endpoint=new URL(origin);
  if(endpoint.origin!==origin||endpoint.protocol!=='https:'||!/^[a-z0-9-]+\.upstash\.io$/.test(endpoint.hostname)||
     typeof token!=='string'||token.length<16||/\s/.test(token)||!Buffer.isBuffer(key)||key.length!==32||
     typeof instance!=='string'||!encoding.test(instance))throw Error('private_receipt_config');
  const secret=Buffer.from(key);
  const mac=x=>createHmac('sha256',secret).update(x).digest();
  async function command(body){
    const r=await fetcher(origin,{method:'POST',redirect:'error',cache:'no-store',
      headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},
      body:JSON.stringify(body),signal:AbortSignal.timeout(3000)});
    if(!r.ok)throw Error('private_receipt_unavailable');
    return (await r.json()).result;
  }
  return {
    // Railway-only: call after checking the expected marker and restart witness.
    async publish({volumeVerified,restartWitnessVerified}){
      if(volumeVerified!==true||restartWitnessVerified!==true)throw Error('host_not_qualified');
      const ts=now();
      if(!Number.isSafeInteger(ts)||ts<=0)throw Error('private_receipt_clock');
      const fields=JSON.stringify(['history-storage-v1',instance,ts]);
      const value=JSON.stringify([fields,mac(fields).toString('base64url')]);
      if(await command(['SET',recordKey,value,'PX',String(TTL)])!=='OK')
        throw Error('private_receipt_unavailable');
    },
    // Vercel-only: fail closed when missing, stale, wrong deployment, or corrupt.
    async verify(){
      const value=await command(['GET',recordKey]);
      if(typeof value!=='string'||value.length>512)return false;
      try{
        const envelope=JSON.parse(value);
        if(!Array.isArray(envelope)||envelope.length!==2||typeof envelope[0]!=='string'||
           typeof envelope[1]!=='string'||!/^[A-Za-z0-9_-]{43}$/.test(envelope[1]))return false;
        const [body,tag]=envelope;
        if(!timingSafeEqual(Buffer.from(tag,'base64url'),mac(body)))return false;
        const fields=JSON.parse(body);
        if(!Array.isArray(fields)||fields.length!==3||fields[0]!=='history-storage-v1'||
           fields[1]!==instance||!Number.isSafeInteger(fields[2]))return false;
        const age=now()-fields[2];
        return age>=0&&age<TTL;
      }catch{return false;}
    },
  };
}
