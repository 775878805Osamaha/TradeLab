// Private operator building block only. No HTTP, credential loading or default
// operator authorization. Cannot re-arm an installation after retirement.
import {randomBytes} from 'node:crypto';
import {ownerPasskeyOrigin} from '../preview-ctrader-host/read-data/owner-passkey-proof.mjs';
import {initialReceipt,privatePasskeyAuthority} from './owner-passkey-enroll.mjs';

const ttl=120_000;
const schema=1;
const exact=(row,keys)=>row!==null&&typeof row==='object'&&
  !Array.isArray(row)&&Object.keys(row).length===keys.length&&keys.every(k=>Object.hasOwn(row,k));
const b64=value=>typeof value==='string'&&/^[A-Za-z0-9_-]{43}$/.test(value)&&
  Buffer.from(value,'base64url').toString('base64url')===value;
const nonce=()=>randomBytes(32).toString('base64url');
const validRev=value=>Number.isSafeInteger(value)&&value>=0&&value<Number.MAX_SAFE_INTEGER;
const mutex=[
  'local current=redis.call("GET",KEYS[1]);',
  'if (current or "")~=ARGV[1] then return 0 end;',
  'if ARGV[2]=="arm" then',
  ' if redis.call("EXISTS",KEYS[3])==1 then return 0 end;',
  ' redis.call("SET",KEYS[2],ARGV[4],"PX",ARGV[5]);',
  'elseif ARGV[2]=="retire" then',
  ' local old=redis.call("GET",KEYS[3]);',
  ' if old then',
  '  if #old>6000 then return 0 end;',
  '  local ok,v=pcall(cjson.decode,old);',
  '  if not ok or type(v)~="table" or v.enabled~=true or v.owner~=ARGV[6]',
  '     or v.account~=tonumber(ARGV[7]) or v.demo~=true or v.permission~="SCOPE_VIEW" then return 0 end;',
  ' end;',
  ' redis.call("SET",KEYS[3],ARGV[4]);redis.call("DEL",KEYS[2]);',
  'else return 0 end;',
  'redis.call("SET",KEYS[1],ARGV[3]);return 1',
].join(' ');

/**
 * The operator and release checks belong to the private control plane. The
 * factory takes pinned configuration at startup; never construct it using
 * borrower-supplied parameters. Its Redis port is separate from the runtime
 * counter-verification port. Explicit permanent retirement is scoped only to
 * the passkey; an existing broker/mobile session has its own retirement path.
 */
export function createPrivatePasskeyCustody({pins,command,authorizeCustodian,verifyRelease}={}){
  const pin=privatePasskeyAuthority({...pins,authorizationEpoch:'A'.repeat(43)});
  if(!pin||pins.origin!==ownerPasskeyOrigin||typeof command!=='function'||
      typeof authorizeCustodian!=='function'||typeof verifyRelease!=='function')
    throw Error('private_passkey_custody_config');
  const base='tl-preview:{owner-data-v1}:passkey:'+pin.installation;
  const config=Object.freeze({origin:ownerPasskeyOrigin,owner:pin.owner,account:pin.account,
    release:pin.release,installation:pin.installation,demo:true,permission:'SCOPE_VIEW'});
  const pinsJSON=JSON.stringify(config);
  const authority=epoch=>privatePasskeyAuthority({...config,authorizationEpoch:epoch});
  const custodyKey=base+':custody',authorityKey=base+':registration-authority',key=base+':enrollment';

  async function eligible(operator,action,signal){
    signal?.throwIfAborted();
    if(await authorizeCustodian(operator,action,config,signal)!==true)return false;
    signal?.throwIfAborted();
    return true;
  }
  async function qualified(signal){
    signal?.throwIfAborted();
    const valid=await verifyRelease(config,signal)===true;
    signal?.throwIfAborted();
    return valid;
  }
  async function read(signal){
    signal?.throwIfAborted();
    const raw=await command(['GET',custodyKey],signal);
    signal?.throwIfAborted();
    return parseCustody(raw);
  }
  function parseCustody(raw){
    if(raw===null)return {raw:null,row:null};
    if(typeof raw!=='string'||raw.length>1600)throw Error('invalid_private_passkey_custody_state');
    const row=JSON.parse(raw);
    if(!exact(row,['schema','pins','revision','phase','epoch','operation'])||
       row.schema!==schema||JSON.stringify(row.pins)!==pinsJSON||
       !validRev(row.revision)||row.revision<1||!['armed','retired'].includes(row.phase)||
       !b64(row.epoch)||!b64(row.operation))throw Error('invalid_private_passkey_custody_state');
    return {raw,row};
  }
  // One atomic snapshot for authority, tombstones and the enrollment.
  // Uses only the existing private operator port. Never call with Preview ACLs.
  async function snapshot(signal){
    signal?.throwIfAborted();
    const rows=await command(['MGET',custodyKey,authorityKey,key],signal);
    signal?.throwIfAborted();
    if(!Array.isArray(rows)||rows.length!==3)throw Error('invalid_private_passkey_snapshot');
    const [raw,current,enrolled]=rows;
    return {row:parseCustody(raw).row,current,enrolled};
  }
  const receipt=(row,repeated)=>Object.freeze({phase:row.phase,revision:row.revision,repeated});
  async function update(action,operator,{expectedRevision,operationId}={},signal){
    if(!validRev(expectedRevision)||!b64(operationId)||!await eligible(operator,action,signal))return null;
    if(action==='arm'&&!await qualified(signal))return null;
    const phase=action==='arm'?'armed':'retired';
    const {raw,row}=await read(signal);
    if(row?.operation===operationId){
      // Retry of the same committed request must not refresh the Redis TTL.
      return row.phase===phase&&row.revision===expectedRevision+1?receipt(row,true):null;
    }
    if((row?.revision??0)!==expectedRevision||row?.phase==='retired'||!validRev(expectedRevision+1))return null;
    const next={schema,pins:config,revision:expectedRevision+1,phase,epoch:nonce(),operation:operationId};
    const side=action==='arm'?authority(next.epoch):
      {enabled:false,owner:pin.owner,account:pin.account,demo:true,permission:'SCOPE_VIEW',
        epoch:next.epoch,revision:next.revision,retired:true};
    if(!await eligible(operator,action,signal))return null;
    signal?.throwIfAborted();
    const applied=await command(['EVAL',mutex,3,custodyKey,authorityKey,key,raw??'',action,
      JSON.stringify(next),JSON.stringify(side),String(ttl),pin.owner,String(pin.account)],signal);
    return applied===1?receipt(next,false):null;
  }
  return Object.freeze({
    arm:(operator,request,signal)=>update('arm',operator,request,signal),
    retire:(operator,request,signal)=>update('retire',operator,request,signal),
    // Read-only diagnosis of one uncertain initial installation. A result
    // cannot act as WebAuthn proof, re-arm the device or grant market access.
    async reconcileInitial(operator,{authorizationEpoch,handle}={},signal){
      const unknown='unconfirmed';
      try{
        if(!b64(authorizationEpoch)||!b64(handle)||!await eligible(operator,'reconcile',signal)||
           !await qualified(signal))return unknown;
        const {row,current,enrolled}=await snapshot(signal);
        if(row?.phase!=='armed'||row.epoch!==authorizationEpoch||current!==null||
           typeof enrolled!=='string'||enrolled.length>6000)return unknown;
        const {initialReceipt:digest,...record}=JSON.parse(enrolled);
        if(typeof digest!=='string'||digest!==initialReceipt(authority(row.epoch),handle,record))
          return unknown;
        return 'confirmed_initial_commit';
      }catch{return unknown;}
    },
    async registrationAuthority(operator,signal){
      if(!await eligible(operator,'enroll',signal)||!await qualified(signal))return null;
      const {row,current,enrolled}=await snapshot(signal);
      if(row?.phase!=='armed')return null;
      const expected=authority(row.epoch);
      return enrolled===null&&JSON.stringify(expected)===current?expected:null;
    },
  });
}
