import {bootstrapChallenge} from './private-registration/bootstrap-challenge.mjs';
import {randomBytes} from 'node:crypto';
import {identityCommand,identityPrefix,identityStages} from './private-registration/identity-stages.mjs';
import {previewStorage} from '../preview-ctrader-host/vercel/preview-storage.mjs';
const nonce=()=>randomBytes(32).toString('base64url');
const hex=()=>randomBytes(32).toString('hex');
export async function identityProof(env,deadline,run){
  const checks={};
  function check(name,ok){checks[name]=ok===true;if(!checks[name])throw Error('stop');}
  try{
    check('window',Number.isSafeInteger(deadline)&&deadline>Date.now()&&deadline-Date.now()<=300000&&/^[a-f0-9]{64}$/.test(run));
    const command=identityCommand(env),binding=previewStorage(env);
    check('once',await command(['SET',identityPrefix+'qa:'+run,'running','NX','EX','300'])==='OK');
    check('withinWindow',Date.now()<deadline);
    const vault='tl-preview:ep39-b:demo-view-vault:';
    for(const [label,bearer,prefix] of [['identity',env.TL_EP39_PREVIEW_B_IDENTITY_TOKEN,vault],['vault',binding.token,identityPrefix]]){
      for(const [index,target] of [prefix,'tl-preview:{owner-data-v1}:','tl-preview:demo-view-vault:','tl-negative:'].entries()){
        for(const op of ['GET','SET']){
          const args=[op,target+'qa:'+nonce()];
          if(op==='SET')args.push('probe','NX','EX','5');
          const res=await fetch(binding.origin,{method:'POST',redirect:'error',cache:'no-store',signal:AbortSignal.timeout(3000),
            headers:{Authorization:'Bearer '+bearer,'Content-Type':'application/json'},body:JSON.stringify(args)});
          const x=await res.json();
          check(label+index+op,[200,400,403].includes(res.status)&&Object.keys(x).length===1&&/^NOPERM\b/.test(x.error));
        }
      }
    }
    const installation=nonce(),pins={installation,sessionId:nonce(),appChallenge:nonce(),command};
    const issued={...pins,authorizationEpoch:nonce()}, bootstrap=bootstrapChallenge(issued);
    const original=Date.now()+30000;
    const tickets=await Promise.all([bootstrap.issue(original),bootstrapChallenge(issued).issue(original)]);
    const ticket=tickets.find(Boolean);
    check('bootstrapOnce',tickets.includes(null)&&!!ticket);
    check('bootstrapBrowser',!await bootstrapChallenge({...issued,sessionId:nonce()}).consume(ticket));
    check('bootstrapInstall',!await bootstrapChallenge({...issued,installation:nonce()}).consume(ticket));
    check('bootstrapEpoch',!await bootstrapChallenge({...issued,authorizationEpoch:nonce()}).consume(ticket));
    check('bootstrapDeadline',!await bootstrap.consume({...ticket,expires:original+1000}));
    const spend=await Promise.all([bootstrap.consume(ticket),bootstrapChallenge(issued).consume(ticket)]);
    check('bootstrapRace',spend.filter(Boolean).length===1);
    check('bootstrapReplay',!await bootstrap.consume(ticket)&&!await bootstrap.issue(original));
    const late=bootstrapChallenge({...issued,authorizationEpoch:nonce()});
    const delayed=await late.issue(Date.now()+1800);
    check('bootstrapShort',!!delayed);
    const stages=identityStages(pins),id=hex(),row={challenge:nonce(),expires:Date.now()+30000};
    check('create',await stages.save(installation,id,row,30000));
    check('duplicate',!await stages.save(installation,id,row,30000));
    check('browser',await identityStages({...pins,sessionId:nonce()}).take(installation,id)===null);
    check('phone',await identityStages({...pins,appChallenge:nonce()}).take(installation,id)===null);
    const race=await Promise.all([stages.take(installation,id),identityStages(pins).take(installation,id)]);
    check('race',race.filter(x=>x?.challenge===row.challenge).length===1&&race.includes(null));
    check('replay',await stages.take(installation,id)===null);
    const dropped=hex();
    check('prepareLoss',await stages.save(installation,dropped,row,30000));
    let committed=false,failed=false;
    const lost=identityStages({...pins,command:async args=>{
      const r=await command(args);
      if(args[0]==='SET'&&r==='OK'){committed=true;throw Error('simulated_ack_loss');}
      return r;
    }});
    try{await lost.take(installation,dropped);}catch{failed=true;}
    check('lostAck',failed&&committed&&await stages.take(installation,dropped)===null);
    let shortKey;
    const short=identityStages({...pins,command:args=>{shortKey=args[1];return command(args);}});
    const last=hex();
    check('short',await short.save(installation,last,row,1800)&&!!await short.take(installation,last));
    check('marker',await command(['GET',shortKey])==='used');
    await new Promise(r=>setTimeout(r,2200));
    check('keepTTL',await command(['GET',shortKey])===null);
    check('bootstrapExpired',!await late.consume(delayed));
    check('onTime',Date.now()<deadline);
    return {complete:true,checks};
  }catch{return {complete:false,checks};}
}
