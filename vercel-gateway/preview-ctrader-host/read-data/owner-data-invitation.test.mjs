import assert from 'node:assert/strict';
import {test} from 'node:test';
import {createOwnerDataCallback} from './owner-data-callback.mjs';
import {createOwnerDataInvitations,createRedisOwnerInvitationStore} from './owner-data-invitation.mjs';

const proof='a'.repeat(43);
const wrongProof='b'.repeat(43);
const owner={owner:'owner_one',account:701,demo:true,permission:'SCOPE_VIEW'};
const operator=Symbol('verified owner');
const other=Symbol('different owner');
function setup(){
  let time=123000;
  const data=new Map();
  const argv=[];
  const now=()=>time;
  const authorizeIssuer=async context=>context===operator?owner:context===other?
    {...owner,account:702}:context==='demo-is-false'?{...owner,demo:false}:null;
  async function fetcher(origin,options){
    assert.equal(origin,'https://dev.upstash.io');
    assert.equal(options.redirect,'error');
    assert.equal(options.cache,'no-store');
    assert.equal(options.headers.Authorization,'Bearer synthetic_credential_only');
    const args=JSON.parse(options.body);
    argv.push(args);
    const [op,key,raw]=args;
    const active=k=>data.get(k)?.expires>time?data.get(k).raw:null;
    let result;
    if(op==='SET'){
      assert.deepEqual(args.slice(3,5),['NX','PX']);
      result=active(key)?null:'OK';
      if(result)data.set(key,{raw,expires:time+Number(args[5])});
    }else if(op==='GET'){
      result=active(key);
    }else{
      assert.equal(op,'EVAL');
      assert.equal(args[2],1);
      result=active(args[3])===args[4]?Number(data.delete(args[3])):0;
    }
    return Response.json({result});
  }
  const isolated=()=>createOwnerDataInvitations({now,authorizeIssuer,
    store:createRedisOwnerInvitationStore({origin:'https://dev.upstash.io',
      token:'synthetic_credential_only',fetcher})});
  return {a:isolated(),b:isolated(),now,advance:ms=>time+=ms,argv};
}

test('only the authenticated operator may issue for the preverified DEMO account',async()=>{
  const {a,b,argv}=setup();
  assert.equal(await a.issue('unverified',{challenge:proof}),null);
  assert.equal(await a.issue('demo-is-false',{challenge:proof}),null);
  assert.equal(await a.issue(operator,{challenge:'invalid'}),null);
  assert.equal(argv.length,0);
  const {invite}=await a.issue(operator,{challenge:proof});
  assert.match(invite,/^[A-Za-z0-9_-]{43}$/);
  assert.ok(!JSON.stringify(argv).includes(invite));
  assert.equal(await b.consume(null,{invite,challenge:wrongProof}),null);
  const grant=await b.consume(null,{invite,challenge:proof});
  assert.deepEqual(grant,{...owner,challenge:proof,expiresUtcMs:423000});
  assert.equal(await a.consume(null,{invite,challenge:proof}),null);
});

test('independent invocations race safely; only one starts the real callback protocol',async()=>{
  const {a,b,now}=setup();
  const {invite}=await a.issue(operator,{challenge:proof});
  const ports=[a,b].map(invitations=>createOwnerDataCallback({
    clientId:'46509_synthetic',key:Buffer.alloc(32,8),consumeOwnerInvitation:invitations.consume,now,
  }));
  const outcomes=await Promise.all(ports.map(p=>p.issue(null,{invite,challenge:proof})));
  assert.equal(outcomes.filter(Boolean).length,1);
  const url=new URL(outcomes.find(Boolean).location);
  assert.equal(url.origin,'https://id.ctrader.com');
  assert.equal(url.searchParams.get('scope'),'accounts');
  assert.ok(url.searchParams.get('state'));
});

test('revocation is account-bound and expiration can never grant or revive an invitation',async()=>{
  const {a,b,advance}=setup();
  const {invite}=await a.issue(operator,{challenge:proof});
  assert.equal(await a.revoke(other,{invite}),false);
  assert.equal(await a.revoke(operator,{invite}),true);
  assert.equal(await b.consume(null,{invite,challenge:proof}),null);
  const next=await a.issue(operator,{challenge:proof});
  advance(300000);
  assert.equal(await b.consume(null,{invite:next.invite,challenge:proof}),null);
  assert.equal(await b.revoke(operator,{invite:next.invite}),false);
});
