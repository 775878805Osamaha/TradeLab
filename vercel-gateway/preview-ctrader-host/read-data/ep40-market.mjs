// EP40 source candidate. No default route, deployment flag or token refresh.
// https://help.ctrader.com/open-api/model-messages/#protooatrader
import {createReadLeaseVault} from './read-lease.mjs';

const address='https://tradelab-ctrader-preview-ro.vercel.app/v1/owner-read/balance';
const headers={'Cache-Control':'no-store','X-Content-Type-Options':'nosniff','Referrer-Policy':'no-referrer'};
const positive=n=>Number.isSafeInteger(n)&&n>0;
const deny=()=>{throw Error('ep40_balance_unavailable');};
const rejected=()=>new Response(null,{status:404,headers});

function asset(value){
  const id=typeof value==='string'&&/^[1-9][0-9]{0,15}$/.test(value)?Number(value):value;
  if(!positive(id))deny();
  return id;
}

// Preserve signed int64 precision even when the JSON response encodes it as
// a string. Missing moneyDigits is ambiguous, so never assume cents or USD.
function decimal(value,scale){
  const raw=Number.isSafeInteger(value)?String(value):value;
  if(typeof raw!=='string'||!/^(?:0|-?[1-9][0-9]{0,18})$/.test(raw)||
     !Number.isInteger(scale)||scale<0||scale>18)deny();
  const amount=BigInt(raw);
  if(BigInt.asIntN(64,amount)!==amount)deny();
  if(!scale)return raw;
  const digits=raw.replace(/^-/,'').padStart(scale+1,'0');
  return (amount<0n?'-':'')+digits.slice(0,-scale)+'.'+digits.slice(-scale);
}

function validBinding(b,now){
  return typeof b?.owner==='string'&&/^[a-zA-Z0-9_-]{1,100}$/.test(b.owner)&&
    positive(b.account)&&b.demo===true&&b.scope==='SCOPE_VIEW'&&
    typeof b.lease==='string'&&/^[A-Za-z0-9_-]{43}$/.test(b.lease)&&
    positive(b.expires)&&b.expires>now();
}

export function createEp40BalanceReader({store,vaultKey,demoChannel,now=Date.now}){
  if(typeof store?.read!=='function'||typeof demoChannel?.ep40DemoTrader!=='function'||
     !Buffer.isBuffer(vaultKey)||vaultKey.length!==32)deny();
  const key=Buffer.from(vaultKey);
  return async function readBalance(binding,signal){
    if(!validBinding(binding,now))deny();
    const {lease,account}=binding;
    // Only expose GET to the vault. Pin this encrypted generation across
    // the broker round trip, including revocation and in-place replacement.
    let initial;
    const vault=createReadLeaseVault({key,now,existingAccessOnly:true,store:{
      async read(id,requestSignal){
        const blob=await store.read(id,requestSignal);
        if(typeof blob!=='string'||(initial!==undefined&&blob!==initial))deny();
        initial=blob;
        return blob;
      }
    }});
    const row=await vault.use(lease,({access,accountId})=>{
      if(accountId!==String(account))deny();
      return demoChannel.ep40DemoTrader(account,access,signal);
    },signal);
    const asOfUtcMs=now();
    await vault.active(lease,signal);
    if(!validBinding(binding,now))deny();
    return {balance:decimal(row.balance,row.moneyDigits),depositAssetId:asset(row.depositAssetId),
      asOfUtcMs,demo:true,scope:'accounts'};
  };
}

// authorize must verify the mobile credential and the current owner binding.
// Client-supplied account IDs and quote tickets cannot authorize this read.
export function createEp40BalanceHttp({authorize,readBalance,now=Date.now}){
  if(typeof authorize!=='function'||typeof readBalance!=='function')deny();
  return async function balanceRequest(req){
    if(req.url!==address||req.method!=='GET'||req.headers.has('cookie')||
       (req.headers.has('origin')&&req.headers.get('origin')!==new URL(address).origin)||
       !/^Bearer [a-zA-Z0-9._-]{1,512}$/.test(req.headers.get('authorization')??''))return rejected();
    const signal=AbortSignal.any([req.signal,AbortSignal.timeout(11000)]);
    try{
      signal.throwIfAborted();
      const b=Object.freeze({...await authorize(req,signal)});
      signal.throwIfAborted();
      if(!validBinding(b,now))return rejected();
      const {balance,depositAssetId,asOfUtcMs,demo,scope}=await readBalance(b,signal);
      signal.throwIfAborted();
      const current=await authorize(req,signal);
      signal.throwIfAborted();
      if(!validBinding(current,now)||['owner','account','lease','expires'].some(k=>current[k]!==b[k])||
         demo!==true||scope!=='accounts'||!positive(depositAssetId)||!positive(asOfUtcMs)||
         asOfUtcMs>now()||now()-asOfUtcMs>11000||typeof balance!=='string'||
         !/^-?(?:0|[1-9][0-9]{0,18})(?:\.[0-9]{1,18})?$/.test(balance))return rejected();
      return Response.json({balance,depositAssetId,asOfUtcMs,demo,scope},{headers});
    }catch{return rejected();}
  };
}
