// Unmounted EP40 composition. No environment lookup, listen(), provider
// authorization, refresh, registration operator or Production routing.
import {createCipheriv,createDecipheriv,createHash,randomBytes} from 'node:crypto';
import {createEp40Authority} from './ep40-authority.mjs';
import {ep40Device} from './ep40-device.mjs';
import {createEp40Enrollment,ep40EnrollmentRoute} from './ep40-enrollment.mjs';
import {fixedOrigin} from './ep40-attestation.mjs';
import {createEp40BalanceHttp,createEp40BalanceReader} from './ep40-market.mjs';
import {createForegroundHttp} from './foreground-http.mjs';
import {createForegroundTicketPorts} from './foreground-read-tickets.mjs';
import {createForegroundVercelServer} from './foreground-vercel.mjs';
import {createOwnerDataSymbols} from './owner-data-http.mjs';
import {createReadLeaseVault} from './read-lease.mjs';
import {createDemoMarketReader} from './read-market.mjs';
import {identityPrefix} from '../../scripts/private-registration/identity-stages.mjs';

const mobile=fixedOrigin+'/auth/ctrader/ep40/';
const read=fixedOrigin+'/v1/owner-read/';
const sha=s=>createHash('sha256').update(s).digest('base64url');
const opaque=s=>typeof s==='string'&&/^[\w-]{43}$/.test(s)&&Buffer.from(s,'base64url').toString('base64url')===s;
const positive=x=>Number.isSafeInteger(x)&&x>0;
const check=ok=>{if(!ok)throw Error('ep40_read_denied');};
const refused=()=>new Response(null,{status:404,headers:{'Cache-Control':'no-store'}});
const ticketKey=t=>identityPrefix+'ep40:ticket:'+sha(t);

// Only a digest of the short-lived bearer enters a ticket. A fresh opaque
// 256-bit capability from createForegroundTicketPorts seals this single row.
// Its raw value never goes to Redis. Both storage key and lane are authenticated.
function seal(ticket,row){
  const iv=randomBytes(12);
  const c=createCipheriv('aes-256-gcm',Buffer.from(ticket,'base64url'),iv);
  c.setAAD(Buffer.from(ticketKey(ticket)));
  const bytes=Buffer.concat([c.update(JSON.stringify(row),'utf8'),c.final()]);
  return Buffer.concat([iv,c.getAuthTag(),bytes]).toString('base64url');
}
function unseal(ticket,raw){
  check(typeof raw==='string'&&raw.length<=2048);
  const bytes=Buffer.from(raw,'base64url');
  check(bytes.length>28&&bytes.toString('base64url')===raw);
  const d=createDecipheriv('aes-256-gcm',Buffer.from(ticket,'base64url'),bytes.subarray(0,12));
  d.setAAD(Buffer.from(ticketKey(ticket)));
  d.setAuthTag(bytes.subarray(12,28));
  return JSON.parse(Buffer.concat([d.update(bytes.subarray(28)),d.final()]).toString('utf8'));
}

function demoVaults(key,now,demoChannel){
  return source=>createReadLeaseVault({key,now,existingAccessOnly:true,store:source,
    async attest(access){
      const data=await demoChannel.request(2149,{accessToken:access});
      check(Array.isArray(data?.ctidTraderAccount)&&data.ctidTraderAccount.length===1);
      const [a]=data.ctidTraderAccount;
      check(typeof a.ctidTraderAccountId==='string'||positive(a.ctidTraderAccountId));
      return {permissionScope:data.permissionScope,
        accounts:[{accountId:String(a.ctidTraderAccountId),isLive:a.isLive}]};
    }});
}

// Private source composition. Callers must provide independently provisioned
// owner evidence, a current verifier from refreshAndroidVerifier and a
// dedicated Demo transport. The market port comes from the same read-only
// vault as balance/history. Never accept a second operator-supplied window.
// No route is mounted and no secret, identity or root is discovered here.
export function createEp40PrivateHost({enabled=false,registration=false,owner,
  verifier,macKey,identityCommand,store,vaultKey,demoChannel,now=Date.now}={}){
  if(enabled===false)return createEp40Router();
  const keys=[macKey,vaultKey,owner?.receiptKeyBytes];
  check(enabled===true&&typeof registration==='boolean'&&owner?.enabled===true&&
    keys.every(k=>Buffer.isBuffer(k)&&k.length===32)&&
    !keys[0].equals(keys[1])&&!keys[0].equals(keys[2])&&!keys[1].equals(keys[2])&&
    typeof now==='function'&&typeof verifier?.verifyDevice==='function'&&
    positive(verifier.expires)&&verifier.expires>now()&&demoChannel?.mode==='demo'&&
    typeof store?.read==='function'&&typeof owner.verifyInventory==='function');
  const {expires,verifyDevice}=verifier;
  const {verifyInventory}=owner;
  const fresh=()=>check(positive(now())&&now()<expires);
  const vault=demoVaults(Buffer.from(vaultKey),now,demoChannel)({
    read:(id,signal)=>store.read(id,signal),
  });
  const {admission,enrollment}=createEp40Authority({...owner,now,
    market:{verifiedAccessWindow:vault.verifiedAccessWindow},
    async verifyInventory(...args){
      fresh();
      const evidence=await verifyInventory(...args);
      fresh();
      return evidence;
    }});
  const device=ep40Device({command:identityCommand,macKey,admission,now,
    async verifyDevice(data){
      fresh();
      const installation=await verifyDevice(data);
      fresh();
      return installation;
    }});
  return createEp40Router({enabled:true,device,identityCommand,store,vaultKey,demoChannel,now,
    enrollment:registration?enrollment:undefined});
}

export function createEp40Router({enabled=false,device,identityCommand,store,vaultKey,demoChannel,now=Date.now,enrollment}={}){
  if(enabled===false)return Object.freeze({http:async()=>refused(),server:createForegroundVercelServer()});
  check(enabled===true&&demoChannel?.mode==='demo'&&Buffer.isBuffer(vaultKey)&&vaultKey.length===32&&
    [device?.http,device?.authorize,device?.authorizeTicket,identityCommand,store?.read,
     demoChannel.request,demoChannel.symbols,demoChannel.symbolDetails,demoChannel.history,
     demoChannel.subscribeWithLifecycle,demoChannel.ep40DemoTrader,now].every(f=>typeof f==='function'));
  // Even a configured read router has no enrollment surface by default.
  const enroll=createEp40Enrollment({enabled:enrollment?.enabled,resolveOwner:enrollment?.resolveOwner,device,now});
  const key=Buffer.from(vaultKey);
  function verified(a){
    check(typeof a?.owner==='string'&&/^[\w-]{1,100}$/.test(a.owner)&&positive(a.account)&&
      a.demo===true&&a.scope==='SCOPE_VIEW'&&positive(a.expires)&&a.expires>now()&&
      opaque(a.installation)&&opaque(a.lease));
    return a;
  }
  async function authenticated(credential,signal){
    check(typeof credential==='string'&&credential.length===131&&credential.split('.').every(opaque));
    const a=verified(await device.authorize(credential,signal));
    signal.throwIfAborted();
    check(a.installation===credential.slice(0,43));
    return a;
  }
  const vaultFor=demoVaults(key,now,demoChannel);
  const active=vaultFor({read:(id,signal)=>store.read(id,signal)}).active;
  // Each request uses an immutable encrypted lease snapshot. No second
  // lookup can silently switch the provider account between checks.
  async function snapshot(lease,signal){
    signal.throwIfAborted();
    const blob=await store.read(lease,signal);
    signal.throwIfAborted();
    check(typeof blob==='string'&&blob.length>0&&blob.length<=9000);
    const vault=vaultFor({read:async id=>id===lease?blob:null});
    return {lease,version:sha(blob),vault,
      market:createDemoMarketReader({vault,demoChannel,now})};
  }
  async function attested(a,signal){
    const view=await snapshot(a.lease,signal);
    const expires=await view.vault.verifiedAccessUntil(a.lease,String(a.account),signal);
    check(expires>now()&&a.expires>now());
    return {...view,expires:Math.min(expires,a.expires)};
  }
  const symbols=createOwnerDataSymbols({enabled:true,async readSymbols(credential,signal,taxonomy){
    const a=await authenticated(credential,signal);
    const view=await attested(a,signal);
    const rows=await view.market.symbols(a.lease,{taxonomy,signal});
    const current=await authenticated(credential,signal);
    check(['owner','account','lease','expires','installation'].every(k=>a[k]===current[k]));
    check((await snapshot(a.lease,signal)).version===view.version&&view.expires>now());
    return rows;
  }});
  const balance=createEp40BalanceHttp({now,
    authorize:(req,signal)=>authenticated(req.headers.get('authorization').slice(7),signal),
    readBalance:createEp40BalanceReader({store,vaultKey:key,demoChannel,now})});

  // The existing foreground adapter passes one AbortSignal for each HTTP
  // read or socket. Never share a mutable "current" grant across requests.
  const sessions=new WeakMap();
  function session(lease,signal){
    signal.throwIfAborted();
    const view=sessions.get(signal);
    check(view?.lease===lease);
    return view.market;
  }
  const market={
    assertSessionActive:active,
    historyPage:(lease,query,signal)=>session(lease,signal).historyPage(lease,query,signal),
    stream:(lease,opts)=>session(lease,opts.signal).stream(lease,opts),
  };
  async function current(record,pin,signal){
    const a=verified(await device.authorizeTicket({installation:pin.installation,digest:pin.digest},signal));
    check(a.installation===pin.installation&&a.expires===pin.until&&a.expires>=record.expires&&
      ['owner','account','lease','demo','scope'].every(k=>a[k]===record[k]));
    const view=await snapshot(a.lease,signal);
    check(view.version===pin.version);
    await view.vault.active(a.lease,signal);
    signal.throwIfAborted();
    check(record.expires>now());
    return view;
  }
  async function issue(input){
    let pin,record;
    // Stage the validated foreground record in this invocation only. The
    // caller receives no ticket until the real SET NX PX has succeeded.
    const local=createForegroundTicketPorts({now,
      store:{read:async()=>null,async putOnce(_key,raw){
        check(!record);
        record=JSON.parse(raw);
        return true;
      }},
      async verifyOwner({ownerSession,account,symbol,signal}){
        const a=await authenticated(ownerSession,signal);
        check(a.account===account);
        const view=await attested(a,signal);
        await view.market.details(a.lease,symbol,signal);
        pin={installation:a.installation,digest:sha(ownerSession),until:a.expires,version:view.version};
        return {...a,symbol,expires:view.expires};
      },
      async verifyBinding(row,signal){
        await current(row,pin,signal);
        return true;
      }});
    const result=await local.issue(input);
    const {ticket,expiresUtcMs}=result;
    const left=expiresUtcMs-now();
    check(opaque(ticket)&&positive(left)&&left<=45000&&record.expires===expiresUtcMs);
    const status=await identityCommand(['SET',ticketKey(ticket),seal(ticket,{record,pin}),
      'NX','PX',String(left)],input.signal);
    input.signal.throwIfAborted();
    check(status==='OK'&&expiresUtcMs>now());
    return result;
  }
  async function authorize(input){
    const {ticket,signal}=input;
    check(opaque(ticket));
    signal.throwIfAborted();
    const key=ticketKey(ticket);
    const raw=await identityCommand(['GET',key],signal);
    const {pin,record,claimed}=unseal(ticket,raw);
    const prior=sessions.get(signal);
    // The first admitted reader claims the encrypted ticket atomically.
    // Only this socket/request may use its claimed state for ongoing checks.
    // A new router or transport must obtain a fresh capability after a loss.
    check(prior?claimed===true&&prior.claim===sha(raw):claimed===undefined);
    check(opaque(pin?.installation)&&opaque(pin.digest)&&opaque(pin.version));
    const verifier=createForegroundTicketPorts({now,verifyOwner:async()=>null,
      store:{putOnce:async()=>false,read:async()=>JSON.stringify(record)},
      async verifyBinding(row,sig){
        const view=await current(row,pin,sig);
        if(prior)return prior.version===view.version&&prior.lease===view.lease;
        const bound=seal(ticket,{record,pin,claimed:true});
        const status=await identityCommand(['SET',key,bound,'IFEQ',raw,'KEEPTTL'],sig);
        sig.throwIfAborted();
        check(status==='OK'&&record.expires>now());
        sessions.set(sig,{...view,claim:sha(bound)});
        return true;
      }});
    return verifier.authorize(input);
  }
  const {ticketRequest,historyRequest}=createForegroundHttp({ports:{issue,authorize},market,now});
  // The separate Node handler is upgrade-only. Its alternate HTTP history
  // and ticket routes are deliberately absent.
  const server=createForegroundVercelServer({enabled:true,authorize,
    market:{stream:market.stream,assertSessionActive:active},expectedOrigin:fixedOrigin});
  async function http(req){
    try{
      if(ep40EnrollmentRoute(req.url))return await enroll(req);
      if(req.headers.has('cookie')||req.headers.has('origin')||req.headers.has('content-encoding'))
        return refused();
      if(['challenge','proof','exchange'].some(path=>req.url===mobile+path))
        return await device.http(req);
      const url=new URL(req.url);
      if(url.origin!==fixedOrigin||url.hash||url.username||url.password)return refused();
      switch(url.origin+url.pathname){
        case read+'balance': return await balance(req);
        case read+'symbols': return await symbols(req);
        case read+'ticket': return await ticketRequest(req);
        case read+'history': return await historyRequest(req);
        default:return refused();
      }
    }catch{return refused();}
  }
  return Object.freeze({http,server});
}
