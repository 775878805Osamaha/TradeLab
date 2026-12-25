// Private host only. No boot-time fetch, trust-on-first-use, mobile roots or
// network fallback. Refresh off the request path and swap the whole verifier.
import {execFile} from 'node:child_process';
import {X509Certificate} from 'node:crypto';
import {mkdtemp, rm, writeFile} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {promisify} from 'node:util';

const run=promisify(execFile);
const check=ok=>{if(!ok)throw Error('attestation_unavailable');};
const statusUrl='https://android.googleapis.com/attestation/status';
const rootsUrl='https://android.googleapis.com/attestation/root';
const maxAge=6*60*60*1000;
const validTime=n=>Number.isSafeInteger(n)&&n>0;
const object=o=>o!==null&&typeof o==='object'&&!Array.isArray(o);

export function statusDeadline(headers,received){
  const cc=headers.get('cache-control')??'';
  const parts=cc.split(',').map(x=>x.trim().toLowerCase());
  const ageLimits=parts.filter(x=>x.startsWith('max-age='));
  check(validTime(received)&&!parts.some(x=>/^(no-cache|no-store)(=|$)/.test(x))&&
    ageLimits.length===1&&/^max-age=[0-9]{1,9}$/.test(ageLimits[0]));
  const date=Date.parse(headers.get('date')??'');
  const age=headers.get('age')??'0';
  check(Number.isFinite(date)&&date<=received+5000&&/^\d{1,9}$/.test(age));
  const ageMs=Math.max(0,received-date,Number(age)*1000);
  const remaining=Math.min(maxAge,Number(ageLimits[0].slice(8))*1000)-ageMs;
  check(remaining>0);
  return received+remaining;
}

// Both input documents are private control-plane data. The caller never
// supplies the trust list via the device POST. Snapshot all mutable inputs.
export function privatePathValidator({roots,status,received,expires,now=Date.now}){
  check(Array.isArray(roots)&&roots.length>0&&roots.length<=16&&
    object(status)&&Object.keys(status).length===1&&object(status.entries)&&
    validTime(received)&&validTime(expires)&&expires>received&&expires-received<=maxAge);
  const anchors=roots.map(raw=>new X509Certificate(raw));
  check(anchors.every(c=>c.ca)&&new Set(anchors.map(c=>c.fingerprint256)).size===anchors.length);
  const unavailable=new Set();
  for(const [serial,item] of Object.entries(status.entries)){
    check(/^[0-9a-f]{1,64}$/.test(serial)&&object(item)&&['SUSPENDED','REVOKED'].includes(item.status));
    unavailable.add(BigInt('0x'+serial).toString(16));
  }
  const fresh=at=>validTime(at)&&at>=received&&at<expires;
  return async function validatePath(chain,stamp){
    let dir;
    try{
      check(fresh(stamp)&&fresh(now())&&Array.isArray(chain)&&chain.length>=2&&chain.length<=8);
      let bytes=0,until=expires;
      const list=chain.map(raw=>{
        check(Buffer.isBuffer(raw)&&raw.length<=8192&&(bytes+=raw.length)<=24576);
        const cert=new X509Certificate(raw);
        check(cert.raw.equals(raw)&&!unavailable.has(BigInt('0x'+cert.serialNumber).toString(16)));
        until=Math.min(until,Date.parse(cert.validTo));
        check(stamp>=Date.parse(cert.validFrom)&&until>stamp);
        return cert;
      });
      const root=list.at(-1);
      check(anchors.some(c=>c.raw.equals(root.raw))&&!list[0].ca&&
        new Set(list.map(c=>c.fingerprint256)).size===list.length);
      for(let i=1;i<list.length;i++){
        check(list[i].ca&&list[i-1].checkIssued(list[i])&&list[i-1].verify(list[i].publicKey));
      }
      // Explicit anchor only. Require the exact path length to prevent a
      // shorter OpenSSL-selected path hiding a supplied certificate.
      dir=await mkdtemp(join(tmpdir(),'tl-pkix-'));
      const save=(name,certs)=>writeFile(join(dir,name),certs.map(c=>c.toString()).join('\n'),
        {mode:0o600,flag:'wx'});
      await save('anchor.pem',[root]);
      await save('leaf.pem',[list[0]]);
      if(list.length>2)await save('chain.pem',list.slice(1,-1));
      const args=['verify','-no-CAfile','-no-CApath','-no-CAstore','-x509_strict',
        '-auth_level','2','-attime',String(Math.floor(stamp/1000)),'-show_chain',
        '-trusted','anchor.pem',...(list.length>2?['-untrusted','chain.pem']:[]),'leaf.pem'];
      const {stdout}=await run('/usr/bin/openssl',args,{cwd:dir,env:{LC_ALL:'C'},
        timeout:3000,maxBuffer:16384});
      const depths=Array.from(stdout.matchAll(/^depth=(\d+):/gm),m=>Number(m[1]));
      const completed=now();
      check(depths.length===list.length&&depths.every((d,i)=>d===i)&&
        completed>=stamp&&completed<until&&fresh(completed));
      return {trusted:true,revocationChecked:list.length,revoked:false,validUntil:until};
    }catch{throw Error('attestation_unavailable');}
    finally{if(dir)await rm(dir,{force:true,recursive:true});}
  };
}

async function official(url,limit,signal){
  const response=await fetch(url,{redirect:'error',signal,credentials:'omit',cache:'no-store'});
  check(response.status===200&&response.url===url&&response.body);
  const received=Date.now();
  const chunks=[];
  let size=0;
  for await(const chunk of response.body){
    check((size+=chunk.length)<=limit);
    chunks.push(chunk);
  }
  const data=JSON.parse(new TextDecoder('utf8',{fatal:true}).decode(Buffer.concat(chunks)));
  return {data,received,headers:response.headers};
}

// Explicit operator refresh. Approved root certificates must still be present
// in Google's current trust set. Never import new anchors automatically.
export async function refreshAndroidVerifier(approvedRoots){
  try{
    check(Array.isArray(approvedRoots)&&approvedRoots.length>0&&approvedRoots.length<=16);
    const pinned=approvedRoots.map(x=>new X509Certificate(x));
    const signal=AbortSignal.timeout(10000);
    const [document,report]=await Promise.all([
      official(rootsUrl,131072,signal),official(statusUrl,4194304,signal)]);
    check(Array.isArray(document.data)&&document.data.length<=16);
    const roots=pinned.filter(c=>document.data.some(pem=>typeof pem==='string'&&
      pem.trim()===c.toString().trim())).map(c=>c.raw);
    const expires=statusDeadline(report.headers,report.received);
    const received=Date.now();
    const validatePath=privatePathValidator({roots,status:report.data,received,expires});
    const {androidProof}=await import('./ep40-attestation.mjs');
    return Object.freeze({expires,verifyDevice:androidProof({trustedRoots:roots,validatePath})});
  }catch{throw Error('attestation_unavailable');}
}
