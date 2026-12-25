// Private, unbundled registration ceremony. This file is not an HTTP handler.
// Neither caller-supplied keys nor a registration response can install anyone.
import {createHash,randomBytes} from 'node:crypto';
import {generateRegistrationOptions,verifyRegistrationResponse,
  generateAuthenticationOptions,verifyAuthenticationResponse} from '@simplewebauthn/server';
import {ownerPasskeyOrigin as origin,ownerPasskeyRpId as rpID} from '../preview-ctrader-host/read-data/owner-passkey-proof.mjs';

const ttl=120_000;
const canonical=(value,max)=>typeof value==='string'&&value.length>0&&value.length<=max&&
  /^[A-Za-z0-9_-]+$/.test(value)&&Buffer.from(value,'base64url').toString('base64url')===value;
const opaque=value=>value?.length===43&&canonical(value,43);
const nonce=()=>randomBytes(32).toString('base64url');
const hash=value=>createHash('sha256').update(value,'ascii').digest('hex');
const counter=value=>Number.isSafeInteger(value)&&value>=0&&value<=0xffffffff;
const validOwner=/^[A-Za-z0-9_-]{1,100}$/;
const validRelease=/^[a-f0-9]{40}$/;

export function privatePasskeyAuthority(value){
  if(value?.demo!==true||value.permission!=='SCOPE_VIEW'||typeof value.owner!=='string'||
     !validOwner.test(value.owner)||!Number.isSafeInteger(value.account)||value.account<1||
     !opaque(value.installation)||!opaque(value.authorizationEpoch)||
     typeof value.release!=='string'||!validRelease.test(value.release))return null;
  const {owner,account,installation,authorizationEpoch,release}=value;
  return {owner,account,installation,authorizationEpoch,release,demo:true,permission:'SCOPE_VIEW'};
}
// Private reconciliation fingerprint, never an authorization capability.
// The proof handle is not persisted. Only a pristine revision-one record
// under the same authority can be reconciled after a lost acknowledgement.
export function initialReceipt(authority,handle,record){
  const a=privatePasskeyAuthority(authority);
  if(!a||!opaque(handle)||record?.revision!==1||!opaque(record.epoch)||
     record.owner!==a.owner||record.account!==a.account||record.enabled!==true||
     record.demo!==true||record.permission!=='SCOPE_VIEW'||
     !canonical(record.credential?.id,1024)||!canonical(record.credential.publicKey,2731)||
     !opaque(record.credential.userHandle)||!counter(record.credential.counter))return null;
  return createHash('sha256').update(JSON.stringify(
    ['tradelab.private.initial.v1',a,handle,record])).digest('hex');
}
const same=(a,b)=>a&&b&&['owner','account','installation','authorizationEpoch','release'].every(k=>a[k]===b[k]);
function validResponse(value,kind,id,user){
  const r=value?.response;
  if(value?.type!=='public-key'||!canonical(value.id,1024)||value.id!==value.rawId||
     !canonical(r?.clientDataJSON,4096))return false;
  try{
    const client=JSON.parse(Buffer.from(r.clientDataJSON,'base64url'));
    if(client?.origin!==origin||(client.crossOrigin!==undefined&&client.crossOrigin!==false)||
       Object.hasOwn(client,'topOrigin'))return false;
  }catch{return false;}
  return kind==='register'?canonical(r.attestationObject,8192):
    value.id===id&&canonical(r.authenticatorData,4096)&&canonical(r.signature,2048)&&
    (r.userHandle==null||r.userHandle===user);
}

/**
 * authorizeOperator must return trusted, qualified operator pins, never pins
 * from a browser request. Store stages are short-lived and destructive-read;
 * installInitial must atomically recheck operator authority, Redis time and
 * absent enrollment. A check earlier in this process cannot replace that CAS.
 */
export function createPrivatePasskeyRegistrar({store,authorizeOperator,now=Date.now}){
  if(typeof authorizeOperator!=='function'||['save','take','installInitial'].some(k=>typeof store?.[k]!=='function'))
    throw Error('private_passkey_registrar_config');
  async function authority(operator,signal){
    signal?.throwIfAborted();
    const value=privatePasskeyAuthority(await authorizeOperator(operator,signal));
    signal?.throwIfAborted();
    return value;
  }
  const live=row=>{
    const left=row?.expires-now();
    return Number.isSafeInteger(left)&&left>0&&left<=ttl;
  };
  async function save(a,kind,data,signal,deadline=Infinity){
    signal?.throwIfAborted();
    const handle=nonce(),start=now(),expires=Math.min(start+ttl,deadline);
    if(!Number.isSafeInteger(expires)||expires<=start)return null;
    const ok=await store.save(a.installation,hash(handle),
      {...data,kind,a,expires},expires-start,signal);
    signal?.throwIfAborted();
    return ok===true&&now()<expires?handle:null;
  }
  async function claim(a,handle,kind,signal){
    if(!opaque(handle))return null;
    const row=await store.take(a.installation,hash(handle),signal);
    signal?.throwIfAborted();
    return row?.kind===kind&&same(a,row.a)&&live(row)&&opaque(row.challenge)?row:null;
  }

  return Object.freeze({
    async begin(operator,signal){
      const a=await authority(operator,signal);
      if(!a)return null;
      const userHandle=nonce();
      const options=await generateRegistrationOptions({rpName:'TradeLab',rpID,
        userName:'tradelab-owner',userID:Buffer.from(userHandle,'base64url'),timeout:ttl,
        attestationType:'none',supportedAlgorithmIDs:[-7,-257],
        authenticatorSelection:{residentKey:'required',userVerification:'required'}});
      if(!opaque(options.challenge)||options.user.id!==userHandle)return null;
      const handle=await save(a,'register',{userHandle,challenge:options.challenge},signal);
      return handle?{handle,options}:null;
    },
    async register(operator,{handle,response}={},signal){
      const a=await authority(operator,signal);
      if(!a)return null;
      const row=await claim(a,handle,'register',signal);
      if(!row||!opaque(row.userHandle)||!validResponse(response,'register'))return null;
      let result;
      try{
        result=await verifyRegistrationResponse({response,expectedChallenge:row.challenge,
          expectedOrigin:origin,expectedRPID:rpID,requireUserVerification:true});
      }catch{return null;}
      const c=result.registrationInfo?.credential;
      if(!result.verified||!live(row)||!canonical(c?.id,1024)||c.id!==response.id||
         !(c.publicKey instanceof Uint8Array)||c.publicKey.length<16||c.publicKey.length>2048||
         !counter(c.counter)||!same(a,await authority(operator,signal))||!live(row))return null;
      const options=await generateAuthenticationOptions({rpID,timeout:row.expires-now(),
        userVerification:'required',allowCredentials:[{id:c.id}]});
      if(!opaque(options.challenge)||!live(row))return null;
      const next=await save(a,'prove',{challenge:options.challenge,
        credential:{id:c.id,publicKey:Buffer.from(c.publicKey).toString('base64url'),
          userHandle:row.userHandle,counter:c.counter}},signal,row.expires);
      return next?{handle:next,options}:null;
    },
    async prove(operator,{handle,response}={},signal){
      const a=await authority(operator,signal);
      if(!a)return null;
      const row=await claim(a,handle,'prove',signal),c=row?.credential;
      if(!row||!canonical(c?.id,1024)||!canonical(c.publicKey,2731)||!opaque(c.userHandle)||
         !counter(c.counter)||!validResponse(response,'prove',c.id,c.userHandle))return null;
      const publicKey=Buffer.from(c.publicKey,'base64url');
      if(publicKey.length<16||publicKey.length>2048)return null;
      let result;
      try{
        result=await verifyAuthenticationResponse({response,expectedChallenge:row.challenge,
          expectedOrigin:origin,expectedRPID:rpID,requireUserVerification:true,
          credential:{id:c.id,publicKey,counter:c.counter}});
      }catch{return null;}
      const next=result.authenticationInfo?.newCounter;
      if(!result.verified||!counter(next)||next<c.counter||!live(row)||
         !same(a,await authority(operator,signal))||!live(row))return null;
      const record={enabled:true,owner:a.owner,account:a.account,demo:true,permission:'SCOPE_VIEW',
        epoch:nonce(),revision:1,credential:{...c,counter:next}};
      const receipt=initialReceipt(a,handle,record);
      if(!receipt)return null;
      record.initialReceipt=receipt;
      signal?.throwIfAborted();
      return (await store.installInitial({authority:a,record,expires:row.expires},signal))===true;
    },
  });
}
