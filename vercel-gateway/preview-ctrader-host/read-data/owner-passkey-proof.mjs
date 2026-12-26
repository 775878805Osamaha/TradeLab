// Owner verification only: no broker calls, redirect, enrollment, or HTTP
// route. No caller-supplied account/owner is ever accepted here.
import {createHash,randomBytes} from 'node:crypto';
import {generateAuthenticationOptions,verifyAuthenticationResponse} from '@simplewebauthn/server';

export const ownerPasskeyOrigin='https://tradelab-ctrader-preview-ro.vercel.app';
export const ownerPasskeyRpId='tradelab-ctrader-preview-ro.vercel.app';
const browserTTL=120000;
const opaque=/^[A-Za-z0-9_-]{43}$/;
const ownerId=/^[A-Za-z0-9_-]{1,100}$/;
const b64=/^[A-Za-z0-9_-]+$/;
const good=(value,pattern)=>typeof value==='string'&&pattern.test(value);
const positive=n=>Number.isSafeInteger(n)&&n>0;
const safeCounter=n=>Number.isSafeInteger(n)&&n>=0&&n<=0xffffffff;
const canonical=(value,max)=>typeof value==='string'&&value.length>0&&value.length<=max&&
  b64.test(value)&&Buffer.from(value,'base64url').toString('base64url')===value;
const idFor=value=>createHash('sha256').update(value,'ascii').digest('hex');

function enrolled(record){
  if(record?.enabled!==true||record.demo!==true||record.permission!=='SCOPE_VIEW'||
     !good(record.owner,ownerId)||!positive(record.account)||
     !good(record.epoch,opaque)||!positive(record.revision)||
     !canonical(record.credential?.id,1024)||!canonical(record.credential?.userHandle,128)||
     !(record.credential.publicKey instanceof Uint8Array)||
     record.credential.publicKey.length<16||record.credential.publicKey.length>2048||
     !safeCounter(record.credential.counter))return null;
  return {...record,credential:{...record.credential,
      publicKey:new Uint8Array(record.credential.publicKey)}};
}

function saneResponse(response,credential){
  if(!response||typeof response!=='object'||response.type!=='public-key'||
     response.id!==credential.id||response.rawId!==credential.id)return false;
  const a=response.response;
  if(!canonical(a?.clientDataJSON,4096))return false;
  try{
    const data=JSON.parse(Buffer.from(a.clientDataJSON,'base64url'));
    if(data?.origin!==ownerPasskeyOrigin||Object.hasOwn(data,'topOrigin')||
       (data.crossOrigin!==undefined&&data.crossOrigin!==false))return false;
  }catch{return false;}
  return canonical(a.authenticatorData,4096)&&
    canonical(a.signature,2048)&&(a.userHandle==null||a.userHandle===credential.userHandle);
}

/**
 * These store ports must operate on owner-controlled private Redis records.
 * claim() atomically takes a challenge once. commitVerified() MUST compare
 * epoch, revision, enabled, credential id, counter and owner/account; bump
 * revision even for zero-count authenticators. Browser cannot write records.
 * A successful return is proof, not an invitation. Only the runtime that
 * produced it can consume it once, after rechecking its enrollment revision.
 */
export function createOwnerPasskeyProof({store,now=Date.now}){
  for(const port of ['readOwner','saveChallenge','claim','commitVerified']){
    if(typeof store?.[port]!=='function')throw Error('passkey_store_config');
  }
  // A plain object copied into an HTTP body cannot be mistaken for proof.
  const issued=new WeakSet();
  function sameOwner(current,binding){
    return current?.epoch===binding?.epoch&&current?.owner===binding?.owner&&
      current?.account===binding?.account;
  }
  return {
    async ownerAvailable(signal){
      signal?.throwIfAborted();
      const current=enrolled(await store.readOwner(signal));
      signal?.throwIfAborted();
      return current!==null;
    },
    async consumeProof(proof,signal){
      if(!proof||typeof proof!=='object'||!issued.delete(proof))return null;
      signal?.throwIfAborted();
      const current=enrolled(await store.readOwner(signal));
      signal?.throwIfAborted();
      if(!current||!sameOwner(current,proof)||current.revision!==proof.revision||
         proof.expiresUtcMs<=now())return null;
      return proof;
    },
    async revalidateBinding(binding,signal){
      const current=enrolled(await store.readOwner(signal));
      signal?.throwIfAborted();
      return current!==null&&sameOwner(current,binding);
    },
    async begin(appChallenge,signal){
      if(!good(appChallenge,opaque))return null;
      signal?.throwIfAborted();
      const current=enrolled(await store.readOwner(signal));
      if(!current)return null;
      const options=await generateAuthenticationOptions({rpID:ownerPasskeyRpId,
        timeout:browserTTL,userVerification:'required',
        // A discoverable passkey is required. Do not enumerate the owner's
        // registered credential ID to the browser requesting a challenge.
        allowCredentials:[]});
      signal?.throwIfAborted();
      if(!good(options.challenge,opaque))throw Error('passkey_challenge_generation');
      const browser=randomBytes(32).toString('base64url');
      const entry={challenge:options.challenge,appChallenge,epoch:current.epoch,
        revision:current.revision,credentialId:current.credential.id,expires:now()+browserTTL};
      if(!await store.saveChallenge(idFor(browser),entry,browserTTL,signal))return null;
      signal?.throwIfAborted();
      return entry.expires>now()?{browser,options}:null;
    },
    async discardUnpublishedChallenge(browser,signal){
      if(!good(browser,opaque))return;
      await store.claim(idFor(browser),signal);
    },
    async finish(browser,response,signal){
      if(!good(browser,opaque))return null;
      signal?.throwIfAborted();
      const challenge=await store.claim(idFor(browser),signal);
      const left=challenge?.expires-now();
      if(!positive(left)||left>browserTTL||!good(challenge.challenge,opaque)||
         !good(challenge.appChallenge,opaque))return null;
      const current=enrolled(await store.readOwner(signal));
      if(!current||current.epoch!==challenge.epoch||current.revision!==challenge.revision||
         current.credential.id!==challenge.credentialId||!saneResponse(response,current.credential))
        return null;
      let result;
      try{
        result=await verifyAuthenticationResponse({response,
          expectedChallenge:challenge.challenge,expectedOrigin:ownerPasskeyOrigin,
          expectedRPID:ownerPasskeyRpId,requireUserVerification:true,
          credential:{id:current.credential.id,publicKey:current.credential.publicKey,
            counter:current.credential.counter}});
      }catch{return null;}
      signal?.throwIfAborted();
      const nextCounter=result.authenticationInfo?.newCounter;
      if(result.verified!==true||!safeCounter(nextCounter)||challenge.expires<=now()||
         current.revision===Number.MAX_SAFE_INTEGER||
         !await store.commitVerified({epoch:current.epoch,revision:current.revision,
           owner:current.owner,account:current.account,credentialId:current.credential.id,
           counter:current.credential.counter,nextCounter,expires:challenge.expires},signal))
        return null;
      signal?.throwIfAborted();
      if(challenge.expires<=now())return null;
      const proof=Object.freeze({owner:current.owner,account:current.account,epoch:current.epoch,
        revision:current.revision+1,demo:true,permission:'SCOPE_VIEW',appChallenge:challenge.appChallenge,
        expiresUtcMs:challenge.expires});
      issued.add(proof);
      return proof;
    },
  };
}
