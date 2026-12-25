// Unmounted EP40 candidate. Trust material is never taken from a mobile request.
import {createHash, verify, X509Certificate} from 'node:crypto';
import {AsnParser} from '@peculiar/asn1-schema';
import {Certificate} from '@peculiar/asn1-x509';
import {AttestationApplicationId, KeyDescription, id_ce_keyDescription} from '@peculiar/asn1-android';

export const fixedOrigin='https://tradelab-ctrader-preview-ro.vercel.app';
export const ep40Signer='7cbca427e30f209d05bd20d1b1ffa5ab475c2fcf6866596eb440e2110a9d4468';
export const ep40Package='com.tradelab.integratedpreview.ctrader';
export const ep40Version=592002;
const requireProof=ok=>{if(!ok)throw Error('unverified_installation')};
const bytes=x=>x instanceof ArrayBuffer?Buffer.from(x):Buffer.from(x.buffer,x.byteOffset,x.byteLength);
const decode=(value,max)=>{
  requireProof(typeof value==='string'&&value.length<=max*2&&/^[\w-]+$/.test(value));
  const raw=Buffer.from(value,'base64url');
  requireProof(raw.length>0&&raw.length<=max&&raw.toString('base64url')===value);
  return raw;
};
const hash=x=>createHash('sha256').update(x).digest('base64url');

export function checkAndroidExtension(raw,nonce){
  const k=AsnParser.parse(raw,KeyDescription);
  const hw=k.teeEnforced, sw=k.softwareEnforced, root=hw.rootOfTrust;
  requireProof(k.attestationVersion>=3&&[1,2].includes(k.attestationSecurityLevel)&&
    [1,2].includes(k.keymasterSecurityLevel)&&bytes(k.attestationChallenge).length===32&&
    bytes(k.attestationChallenge).toString('base64url')===nonce&&
    root?.deviceLocked===true&&root.verifiedBootState===0&&bytes(root.verifiedBootKey).length>0&&
    hw.origin===0&&hw.algorithm===3&&hw.ecCurve===1&&hw.keySize===256&&
    hw.purpose?.length===1&&hw.purpose[0]===2&&hw.digest?.length===1&&hw.digest[0]===4&&
    hw.allApplications===undefined&&sw.allApplications===undefined&&
    sw.attestationApplicationId&&hw.attestationApplicationId===undefined);
  const app=AsnParser.parse(bytes(sw.attestationApplicationId),AttestationApplicationId);
  requireProof(app.packageInfos.length===1&&app.signatureDigests.length===1&&
    bytes(app.packageInfos[0].packageName).equals(Buffer.from(ep40Package))&&
    app.packageInfos[0].version===ep40Version&&bytes(app.signatureDigests[0]).toString('hex')===ep40Signer);
  return true;
}

// The private host must provide fresh trusted Google roots, full path validation
// and certificate status for this entire ordered chain. No permissive default.
export function androidProof({trustedRoots,validatePath,now=Date.now}){
  requireProof(Array.isArray(trustedRoots)&&trustedRoots.length&&typeof validatePath==='function');
  const roots=trustedRoots.map(x=>new X509Certificate(x));
  return async({proof,operation,challenge,appChallenge,initialChallenge})=>{
    try{
      const {chain,signature,keyId}=proof;
      requireProof(['pair','resume','disconnect'].includes(operation)&&
        [challenge,appChallenge,initialChallenge].every(x=>decode(x,32).length===32)&&
        challenge!==appChallenge&&(operation!=='pair'||initialChallenge===challenge));
      requireProof(Array.isArray(chain)&&chain.length>=2&&chain.length<=8);
      let size=0;
      const list=chain.map(value=>{
        const raw=decode(value,8192), cert=new X509Certificate(raw);
        size+=raw.length;
        requireProof(raw.equals(cert.raw)&&size<=24576);
        return cert;
      });
      const leaf=list[0], publicKey=leaf.publicKey;
      requireProof(!leaf.ca&&publicKey.asymmetricKeyType==='ec'&&
        publicKey.asymmetricKeyDetails.namedCurve==='prime256v1'&&
        hash(publicKey.export({type:'spki',format:'der'}))===keyId&&
        verify('sha256',Buffer.from(['tradelab.ep40.device.v1',fixedOrigin,operation,challenge,appChallenge].join('\n')),
          publicKey,decode(signature,80)));
      requireProof(roots.some(r=>r.ca&&r.raw.equals(list.at(-1).raw)));
      const stamp=now();
      let description,provisioning;
      for(let i=list.length-1;i>=0;--i){
        const cert=list[i], issuer=list[i+1];
        requireProof(Date.parse(cert.validFrom)<=stamp&&stamp<Date.parse(cert.validTo)&&
          (!issuer||(issuer.ca&&cert.checkIssued(issuer)&&cert.verify(issuer.publicKey))));
        const exts=AsnParser.parse(cert.raw,Certificate).tbsCertificate.extensions??[];
        for(const ext of exts){
          // Walk from the root. Reject extended chains, duplicate statements
          // and attestations for keys other than the proof-of-possession key.
          if(ext.extnID===id_ce_keyDescription){
            requireProof(!description&&i===0);
            description=bytes(ext.extnValue);
          }
          if(ext.extnID==='1.3.6.1.4.1.11129.2.1.30'){
            requireProof(!provisioning&&i===1);
            provisioning=true;
          }
        }
      }
      requireProof(description&&checkAndroidExtension(description,initialChallenge));
      const status=await validatePath(list.map(c=>Buffer.from(c.raw)),stamp);
      requireProof(status?.trusted===true&&status.revocationChecked===list.length&&
        status.revoked===false&&Number.isSafeInteger(status.validUntil)&&status.validUntil>now());
      return keyId;
    }catch{throw Error('unverified_installation')}
  };
}
