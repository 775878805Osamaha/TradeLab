// Private operator building block only. No HTTP, credential loading or default
// operator authorization. Cannot re-arm an installation after retirement.
import {randomBytes} from 'node:crypto';
import {ownerPasskeyOrigin} from '../preview-ctrader-host/read-data/owner-passkey-proof.mjs';
import {ownerRegistrationKey,ownerRegistrationBinding,sessionDigest} from './owner-passkey-enroll-store.mjs';
import {initialReceipt,privatePasskeyAuthority} from './owner-passkey-enroll.mjs';

const ttl=120_000;
const schema=1;
const exact=(row,keys)=>row!==null&&typeof row==='object'&&
  !Array.isArray(row)&&Object.keys(row).length===keys.length&&keys.every(k=>Object.hasOwn(row,k));
const b64=value=>typeof value==='string'&&/^[A-Za-z0-9_-]{43}$/.test(value)&&
  Buffer.from(value,'base64url').toString('base64url')===value;
const nonce=()=>randomBytes(32).toString('base64url');
const validRev=value=>Number.isSafeInteger(value)&&value>=0&&value<Number.MAX_SAFE_INTEGER;
// Private operator only. All four keys share the owner-data-v1 hash tag.
// Reservation ownership persists through timeout or a lost acknowledgement.
// Only the short-lived registration authority itself conveys permission.
const mutex=[
  'local current=redis.call("GET",KEYS[1]);',
  'if (current and (ARGV[1]=="" or current~=ARGV[1])) or (not current and ARGV[1]~="") then return 0 end;',
  'local occupied=redis.call("GET",KEYS[4]);',
  'if occupied then',
  ' if not current or #occupied>600 then return 0 end;',
  ' local ok,r=pcall(cjson.decode,occupied);',
  ' if not ok or type(r)~="table" or r.binding~=ARGV[8]',
  '    or (r.state~="initial_reserved" and r.state~="enrolled") then return 0 end;',
  ' if r.state=="initial_reserved" and (type(r.expires)~="number" or r.expires<=0',
  '    or type(r.browserDigest)~="string" or #r.browserDigest~=43) then return 0 end;',
  ' if ARGV[2]=="arm" and r.state~="initial_reserved" then return 0 end;',
  'end;',
  'if ARGV[2]=="arm" then',
  ' if redis.call("EXISTS",KEYS[2],KEYS[3])~=0 then return 0 end;',
  ' local t=redis.call("TIME");',
  ' local ms=tonumber(t[1])*1000+math.floor(tonumber(t[2])/1000);',
  ' local left=tonumber(ARGV[5])-ms;',
  ' if left<=0 or left>120000 or tonumber(ARGV[10])>ms then return 0 end;',
  ' redis.call("SET",KEYS[4],ARGV[9]);',
  ' redis.call("SET",KEYS[2],ARGV[4],"PX",left);',
  'elseif ARGV[2]=="retire" then',
  ' local old=redis.call("GET",KEYS[3]);',
  ' if not current and not old then return 0 end;',
  ' if old then',
  '  if #old>6000 then return 0 end;',
  '  local ok,v=pcall(cjson.decode,old);',
  '  if not ok or type(v)~="table" or v.enabled~=true or v.owner~=ARGV[6]',
  '     or v.account~=tonumber(ARGV[7]) or v.demo~=true or v.permission~="SCOPE_VIEW" then return 0 end;',
  ' end;',
  ' redis.call("SET",KEYS[3],ARGV[4]);redis.call("DEL",KEYS[2]);',
  ' redis.call("SET",KEYS[4],ARGV[9]);',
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
export function createPrivatePasskeyCustody({pins,command,authorizeCustodian,verifyRelease,
  sessionId,verifyOwnerInventory,now=Date.now}={}){
  const pin=privatePasskeyAuthority({...pins,authorizationEpoch:'A'.repeat(43)});
  if(!pin||pins.origin!==ownerPasskeyOrigin||typeof command!=='function'||
      typeof authorizeCustodian!=='function'||typeof verifyRelease!=='function')
    throw Error('private_passkey_custody_config');
  const base='tl-preview:{owner-data-v1}:passkey:'+pin.installation;
  const config=Object.freeze({origin:ownerPasskeyOrigin,owner:pin.owner,account:pin.account,
    release:pin.release,installation:pin.installation,demo:true,permission:'SCOPE_VIEW'});
  const pinsJSON=JSON.stringify(config);
  const authority=epoch=>privatePasskeyAuthority({...config,authorizationEpoch:epoch});
  const ownerKey=ownerRegistrationKey(pin.owner),browserDigest=sessionDigest(sessionId);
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
  // Independent operator evidence must include the inventory of *all*
  // installations, including those predating owner-wide reservations.
  // An absent Redis row never implies a first enrollment.
  async function verifiedInventory(operator,operationId,signal){
    if(!browserDigest||typeof verifyOwnerInventory!=='function')return null;
    const target=Object.freeze({...config,operationId,browserDigest});
    const inventory=await verifyOwnerInventory(operator,target,signal);
    signal?.throwIfAborted();
    if(inventory?.state!=='verified_no_prior_enrollment'||
       !Object.keys(target).every(k=>inventory[k]===target[k]))return null;
    const {issued,expires}=inventory,stamp=now();
    if(!Number.isSafeInteger(issued)||issued<=0||!Number.isSafeInteger(expires)||issued>stamp||
       expires<=stamp||expires-issued>ttl)return null;
    return {issued,expires};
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
    const rows=await command(['MGET',custodyKey,authorityKey,key,ownerKey],signal);
    signal?.throwIfAborted();
    if(!Array.isArray(rows)||rows.length!==4)throw Error('invalid_private_passkey_snapshot');
    const [raw,current,enrolled,owner]=rows;
    return {row:parseCustody(raw).row,current,enrolled,owner};
  }
  async function registrationReservation(operator,signal){
    if(!browserDigest||!await eligible(operator,'enroll',signal)||!await qualified(signal))return null;
    const {row,current,enrolled,owner}=await snapshot(signal);
    if(row?.phase!=='armed'||enrolled!==null||typeof owner!=='string'||owner.length>600)return null;
    const expected=authority(row.epoch);
    if(JSON.stringify(expected)!==current)return null;
    const slot=JSON.parse(owner),stamp=now();
    if(!exact(slot,['state','binding','browserDigest','expires'])||slot.state!=='initial_reserved'||
       slot.binding!==ownerRegistrationBinding(expected)||slot.browserDigest!==browserDigest||
       !Number.isSafeInteger(slot.expires)||slot.expires<=stamp||slot.expires-stamp>ttl)return null;
    return {...expected,state:slot.state,browserDigest,expires:slot.expires};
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
    const first=action==='arm'?await verifiedInventory(operator,operationId,signal):null;
    if(action==='arm'&&!first)return null;
    const next={schema,pins:config,revision:expectedRevision+1,phase,epoch:nonce(),operation:operationId};
    const side=action==='arm'?authority(next.epoch):
      {enabled:false,owner:pin.owner,account:pin.account,demo:true,permission:'SCOPE_VIEW',
        epoch:next.epoch,revision:next.revision,retired:true};
    if(!await eligible(operator,action,signal))return null;
    signal?.throwIfAborted();
    const prior=row?ownerRegistrationBinding(authority(row.epoch)):'';
    const binding=ownerRegistrationBinding(authority(next.epoch));
    const slot=first?{state:'initial_reserved',binding,browserDigest,expires:first.expires}:
      {state:'retired',binding};
    const applied=await command(['EVAL',mutex,4,custodyKey,authorityKey,key,ownerKey,raw??'',action,
      JSON.stringify(next),JSON.stringify(side),String(first?.expires??0),pin.owner,String(pin.account),
      prior,JSON.stringify(slot),String(first?.issued??0)],signal);
    signal?.throwIfAborted();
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
        const {row,current,enrolled,owner}=await snapshot(signal);
        if(row?.phase!=='armed'||row.epoch!==authorizationEpoch||current!==null||
           typeof enrolled!=='string'||enrolled.length>6000)return unknown;
        if(owner!==JSON.stringify({state:'enrolled',binding:ownerRegistrationBinding(authority(row.epoch))}))
          return unknown;
        const {initialReceipt:digest,...record}=JSON.parse(enrolled);
        if(typeof digest!=='string'||digest!==initialReceipt(authority(row.epoch),handle,record))
          return unknown;
        return 'confirmed_initial_commit';
      }catch{return unknown;}
    },
    registrationReservation,
    async registrationAuthority(operator,signal){
      return privatePasskeyAuthority(await registrationReservation(operator,signal));
    },
  });
}
