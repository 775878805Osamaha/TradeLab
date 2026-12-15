import assert from 'node:assert/strict';
import test from 'node:test';
import {createPrivateOwnerOperator,createPrivateOwnerSessionRetirement} from './owner-operator.mjs';
import {createOwnerDataInvitations,createRedisOwnerInvitationStore}
  from '../preview-ctrader-host/read-data/owner-data-invitation.mjs';

const origin='https://tradelab-ctrader-preview-ro.vercel.app',release='1'.repeat(40),now=()=>300000;
const env={VERCEL_ENV:'production',PREVIEW_CTRADER_ENABLE_PRIVATE_OPERATOR:'true',
  PREVIEW_CTRADER_REGISTERED_APPLICATION_ID:'46509',
  PREVIEW_CTRADER_REGISTERED_CALLBACK:origin+'/auth/ctrader/preview34/callback',
  PREVIEW_CTRADER_OPERATOR_OWNER:'owner901',PREVIEW_CTRADER_OPERATOR_DEMO_ACCOUNT:'42',
  PREVIEW_CTRADER_OPERATOR_RELEASE_SHA:release,KV_REST_API_URL:'https://fixture.upstash.io',
  KV_REST_API_TOKEN:'fixture-authentication-only'};
const receipt={release,origin,checkedUtcMs:now(),protectedStage:true,hostedRedis:true,
  exactCallback:true,androidAppLinks:true,compatibleSignedBuild:true};
const assertNoIo=()=>assert.fail('unexpected Redis IO');
const challenge='A'.repeat(43);

test('operator requires pinned scope and one fresh qualification for every release gate before touching Redis',async()=>{
  const verifyRelease=async()=>receipt;
  for(const patch of [{VERCEL_ENV:'preview'},{PREVIEW_CTRADER_ENABLE_PRIVATE_OPERATOR:'false'},
      {PREVIEW_CTRADER_OPERATOR_DEMO_ACCOUNT:'042'},
      {PREVIEW_CTRADER_OPERATOR_RELEASE_SHA:'current'},
      {PREVIEW_CTRADER_REGISTERED_CALLBACK:'https://example.org/callback'}]){
    assert.throws(()=>createPrivateOwnerOperator({env:{...env,...patch},verifyRelease,fetcher:assertNoIo}),
      /private_owner_operator_not_configured/);
  }
  for(const patch of [{hostedRedis:false},{exactCallback:false},{compatibleSignedBuild:false},
      {protectedStage:false},{androidAppLinks:false},{checkedUtcMs:now()+1},{checkedUtcMs:-1},
      {release:'2'.repeat(40)},{origin:'https://example.org'}]){
    const op=createPrivateOwnerOperator({env,now,fetcher:assertNoIo,verifyRelease:async()=>({...receipt,...patch})});
    await assert.rejects(op.deliverInvitation({challenge,deliver:assertNoIo}),/owner_release_not_qualified/);
  }
});
function fixture(){
  const data=new Map();
  const fetcher=async (_,{body})=>{
    const [method,a,b,c,d]=JSON.parse(body);
    let result;
    if(method==='SET'){data.set(a,b);result='OK';}
    else if(method==='GET')result=data.get(a)??null;
    else if(method==='EVAL')result=data.get(c)===d&&data.delete(c)?1:0;
    else assert.fail(method);
    return Response.json({result});
  };
  const op=createPrivateOwnerOperator({env,now,fetcher,verifyRelease:async()=>receipt});
  const worker=createOwnerDataInvitations({store:createRedisOwnerInvitationStore({
    origin:env.KV_REST_API_URL,token:env.KV_REST_API_TOKEN,fetcher}),authorizeIssuer:async()=>null,now});
  return {op,worker,data};
}
test('private delivery exposes no token in the result and serves a single account-bound challenge',async()=>{
  const {op,worker}=fixture();let proof;
  const result=await op.deliverInvitation({challenge,account:99,owner:'other',deliver:async data=>{
    const url=new URL(data.url);
    assert.equal(url.origin,origin);assert.equal(url.search,'');
    assert.equal(url.pathname,'/auth/ctrader/preview34/data-start');
    const args=new URLSearchParams(url.hash.slice(1));
    proof={invite:args.get('invite'),challenge:args.get('challenge')};
    return true;
  }});
  assert.deepEqual(result,{delivered:true,expiresUtcMs:600000});
  assert.equal(await worker.consume(null,{...proof,challenge:'B'.repeat(43)}),null);
  assert.deepEqual(await worker.consume(null,proof),{owner:'owner901',account:42,challenge,
    demo:true,permission:'SCOPE_VIEW',expiresUtcMs:600000});
  assert.equal(await worker.consume(null,proof),null);
});
test('private failed delivery retires the fresh invite even when upstream cancelled',async()=>{
  const {op,data}=fixture();const control=new AbortController();
  await assert.rejects(op.deliverInvitation({challenge,signal:control.signal,deliver:async()=>{
    assert.equal(data.size,1);control.abort();throw Error('unverified transport');
  }}),/delivery_failed_invitation_retired/);
  assert.equal(data.size,0);
});

test('recovery rejects unpinned account and shared or invalid keys before touching Redis',()=>{
  const ready={...env,PREVIEW_CTRADER_OWNER_MOBILE_KEY_B64:Buffer.alloc(32,1).toString('base64'),
    PREVIEW_CTRADER_OWNER_VAULT_KEY_B64:Buffer.alloc(32,2).toString('base64')};
  for(const patch of [{VERCEL_ENV:'preview'},{PREVIEW_CTRADER_ENABLE_PRIVATE_OPERATOR:'false'},
    {PREVIEW_CTRADER_OPERATOR_OWNER:''},{PREVIEW_CTRADER_OPERATOR_DEMO_ACCOUNT:'042'},
    {PREVIEW_CTRADER_OWNER_VAULT_KEY_B64:ready.PREVIEW_CTRADER_OWNER_MOBILE_KEY_B64},
    {PREVIEW_CTRADER_OWNER_VAULT_KEY_B64:Buffer.alloc(32).toString('base64')}])
    assert.throws(()=>createPrivateOwnerSessionRetirement({env:{...ready,...patch},fetcher:assertNoIo}),
      /private_owner_retirement_not_configured/);
  assert.equal(typeof createPrivateOwnerSessionRetirement({env:ready,fetcher:assertNoIo}),'function');
});
