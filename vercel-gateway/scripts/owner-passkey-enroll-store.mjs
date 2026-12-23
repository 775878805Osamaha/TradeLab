// An operator-only store adapter. No credentials are resolved here; the private
// control plane must supply a pinned Redis command port. This file isn't served.
import {privatePasskeyAuthority} from './owner-passkey-enroll.mjs';

const ns='tl-preview:{owner-data-v1}:passkey:';
const stageId=/^[a-f0-9]{64}$/;
const safe=(value,n)=>typeof value==='string'&&value.length>0&&value.length<=n;
const consume='local v=redis.call("GET",KEYS[1]); if not v then return false end; redis.call("DEL",KEYS[1]); return v';
const commit=[
  'local t=redis.call("TIME");',
  'local ms=tonumber(t[1])*1000+math.floor(tonumber(t[2])/1000);',
  'local expires=tonumber(ARGV[3]);',
  'if ms>=expires or expires-ms>120000 or redis.call("GET",KEYS[1])~=ARGV[1] then return 0 end;',
  'local custody=redis.call("GET",KEYS[3]);',
  'if not custody or #custody>1600 then return 0 end;',
  'local ok,v=pcall(cjson.decode,custody);',
  'if not ok or type(v)~="table" or v.schema~=1 or v.phase~="armed" or v.epoch~=ARGV[4]',
  '   or type(v.pins)~="table" or v.pins.owner~=ARGV[5] or v.pins.account~=tonumber(ARGV[6])',
  '   or v.pins.release~=ARGV[7] or v.pins.installation~=ARGV[8]',
  '   or v.pins.permission~="SCOPE_VIEW" or v.pins.demo~=true then return 0 end;',
  'if redis.call("SET",KEYS[2],ARGV[2],"NX") then redis.call("DEL",KEYS[1]);return 1 end;return 0',
].join(' ');

export function createPrivatePasskeyEnrollmentStore({installation,command}={}){
  if(typeof installation!=='string'||installation.length!==43||
     !/^[A-Za-z0-9_-]{43}$/.test(installation)||
     Buffer.from(installation,'base64url').toString('base64url')!==installation||
     typeof command!=='function')throw Error('private_enrollment_store_config');
  const key=ns+installation;
  const stage=(lane,id)=>{
    if(lane!==installation||typeof id!=='string'||!stageId.test(id))
      throw Error('private_enrollment_stage_identity');
    return key+':registration:'+id;
  };
  return Object.freeze({
    async save(lane,id,row,ttl,signal){
      signal?.throwIfAborted();
      const raw=JSON.stringify(row);
      if(!safe(raw,5500)||!Number.isSafeInteger(ttl)||ttl<1||ttl>120000)return false;
      return await command(['SET',stage(lane,id),raw,'NX','PX',String(ttl)],signal)==='OK';
    },
    async take(lane,id,signal){
      signal?.throwIfAborted();
      const raw=await command(['EVAL',consume,1,stage(lane,id)],signal);
      signal?.throwIfAborted();
      if(raw==null||raw===false)return null;
      if(!safe(raw,5500))throw Error('invalid_private_enrollment_stage');
      const row=JSON.parse(raw);
      return row&&typeof row==='object'&&!Array.isArray(row)?row:null;
    },
    async installInitial({authority,record,expires},signal){
      signal?.throwIfAborted();
      const pins=privatePasskeyAuthority(authority),raw=JSON.stringify(record);
      if(pins?.installation!==installation||!Number.isSafeInteger(expires)||expires<=0||
         record?.owner!==pins.owner||record.account!==pins.account||
         record.demo!==true||record.permission!=='SCOPE_VIEW'||record.enabled!==true||
         record.revision!==1||!safe(raw,6000))return false;
      return await command(['EVAL',commit,3,key+':registration-authority',key+':enrollment',
        key+':custody',JSON.stringify(pins),raw,String(expires),pins.authorizationEpoch,
        pins.owner,String(pins.account),pins.release,pins.installation],signal)===1;
    },
  });
}
