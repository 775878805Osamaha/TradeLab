import assert from 'node:assert/strict';
import {test} from 'node:test';
import {deploymentPaths,ownerConnectPaths} from '../preview-ctrader-host/vercel/owner-entry.mjs';
import {qualifyOwnerRouteInventory as qualify} from './qualify-owner-route-inventory.mjs';

const base='/auth/ctrader/preview34';
const connect=base+'/owner-connect';
test('serving legacy deployment has working App Links mapping but no current owner routes',()=>{
  const result=qualify({complete:true,format:'vercel-output',
    functions:['/api/owner','/api/owner-callback','/api/readiness','/api/readonly'],
    rewrites:[
      {source:base+'/owner-check',destination:'/api/owner'},
      {source:base+'/readiness',destination:'/api/readiness'},
      {source:base+'/callback',destination:'/api/owner-callback'},
      {source:'/tradelab-preview34/ctrader-return',destination:'/api/readonly?__tl=return'},
      {source:'/.well-known/assetlinks.json',destination:'/api/readonly?__tl=links'},
    ]});
  assert.equal(result.checks['/.well-known/assetlinks.json'],'function_present');
  assert.equal(result.checks[connect],'missing');
  assert.equal(result.checks[connect+'/readiness'],'missing');
  assert.equal(result.requiredRoutesPresent,false);
});
test('default source prebuilt inventory cannot qualify owner-connect',()=>{
  const result=qualify({complete:true,format:'prebuilt',functions:deploymentPaths});
  assert.equal(result.requiredRoutesPresent,false);
  for(const path of ownerConnectPaths) assert.equal(result.checks[path],'missing');
});
test('guarded candidate path inventory proves routes only, never OAuth or runtime',()=>{
  const result=qualify({complete:true,format:'prebuilt',functions:[...deploymentPaths,...ownerConnectPaths]});
  assert.equal(result.requiredRoutesPresent,true);
  assert.equal(result.runtimeQualified,false);
  assert.equal(result.ownerOAuthQualified,false);
});
test('do not count wildcards, targets without a function, truncated or conflicting metadata',()=>{
  const good={complete:true,format:'vercel-output',functions:['/api/index']};
  const guards={source:connect,destination:'/api/absent?some=ignored'};
  const result=qualify({...good,rewrites:[guards,{source:'/auth/ctrader/:path*',destination:'/api/index'}]});
  assert.equal(result.checks[connect],'rewrite_target_missing');
  assert.equal(result.checks[connect+'/readiness'],'missing');
  assert.throws(()=>qualify({...good,complete:false}),/incomplete/);
  assert.throws(()=>qualify({...good,rewrites:[guards,{...guards,destination:'/api/index'}]}),/ambiguous/);
  assert.throws(()=>qualify({...good,rewrites:[{...guards,destination:'https://example.invalid'}]}),/ambiguous/);
});
