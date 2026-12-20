#!/usr/bin/env node
// Non-authenticating production smoke test. No redirects, credentials,
// account data, Redis, authorization codes, or browser proofs are sent.
import {pathToFileURL} from 'node:url';

const origin='https://tradelab-ctrader-preview-ro.vercel.app';
const prefix='/auth/ctrader/preview34';
const connect=prefix+'/owner-connect';
const signer='7C:BC:A4:27:E3:0F:20:9D:05:BD:20:D1:B1:FF:A5:AB:47:5C:2F:CF:68:66:59:6E:B4:40:E2:11:0A:9D:44:68';
const paths={links:'/.well-known/assetlinks.json', readiness:connect+'/readiness',
  page:connect, callback:prefix+'/callback', fallback:'/tradelab-preview34/ctrader-return'};
const exact=(value,keys)=>value&&typeof value==='object'&&!Array.isArray(value)&&
  Object.keys(value).length===keys.length&&keys.every(key=>Object.hasOwn(value,key));

async function boundedBody(response,signal){
  const reader=response.body?.getReader();
  if(!reader)return '';
  const bytes=new Uint8Array(8192);
  let n=0;
  try{
    for(;;){
      signal.throwIfAborted();
      const next=await reader.read();
      signal.throwIfAborted();
      if(next.done)break;
      if(next.value.length>bytes.length-n)throw Error('response_limit');
      bytes.set(next.value,n);
      n+=next.value.length;
    }
    return new TextDecoder('utf-8',{fatal:true}).decode(bytes.subarray(0,n));
  }finally{
    void reader.cancel().catch(()=>{});
  }
}
function json(response,body){
  if(!/^application\/json(?:\s*;|$)/i.test(response.headers.get('content-type')??''))return null;
  try{return JSON.parse(body);}catch{return null;}
}
function linksMatch(a){
  const row=Array.isArray(a)&&a.length===1?a[0]:null,t=row?.target;
  return exact(row,['relation','target'])&&exact(t,['namespace','package_name','sha256_cert_fingerprints'])&&
    JSON.stringify(row.relation)==='["delegate_permission/common.handle_all_urls"]'&&
    t.namespace==='android_app'&&t.package_name==='com.tradelab.integratedpreview.ctrader'&&
    JSON.stringify(t.sha256_cert_fingerprints)===JSON.stringify([signer]);
}
function readinessMatches(j){
  return exact(j,['enabled','protocol','scope','ownerVerification','demoOnly'])&&
    j.enabled===true&&j.protocol==='tradelab.ctrader.owner-connect.v1'&&
    j.scope==='accounts'&&j.ownerVerification==='passkey_uv_required'&&j.demoOnly===true;
}
function result(name,response,body){
  const status=response.status;
  if(status>=300&&status<400)return 'unexpected_redirect';
  if(status===401||status===403)return 'hosting_access_blocked';
  if(status===404){
    if(response.headers.get('x-vercel-error')==='NOT_FOUND'||
       /^The page could not be found\s+NOT_FOUND(?:\s|$)/.test(body))
      return 'hosting_route_missing';
    if(body===''&&response.headers.get('cache-control')==='no-store')
      return 'application_denied';
    return 'not_found_unclassified';
  }
  if(status!==200)return 'unexpected_status';
  if(name==='links')return linksMatch(json(response,body))?'matched':'association_mismatch';
  if(response.headers.get('cache-control')!=='no-store'||response.headers.has('set-cookie'))
    return 'unsafe_public_response';
  if(name==='readiness')return readinessMatches(json(response,body))?'matched':'contract_mismatch';
  if(name==='fallback'){
    return /^text\/html(?:\s*;|$)/i.test(response.headers.get('content-type')??'')&&
      response.headers.get('content-security-policy')==="default-src 'none'; frame-ancestors 'none'"
      ?'matched':'contract_mismatch';
  }
  // An anonymous request should never receive an owner page or a callback
  // response indicating success. No simulated code is sent to production.
  return 'unexpected_public_success';
}
export async function qualifyOwnerPublic({fetcher=fetch}={}){
  const checks=await Promise.all(Object.entries(paths).map(async ([name,path])=>{
    const target=origin+path,signal=AbortSignal.timeout(7000);
    try{
      const response=await fetcher(target,{method:'GET',redirect:'manual',credentials:'omit',
        cache:'no-store',referrerPolicy:'no-referrer',signal});
      if(response.redirected||(response.url&&response.url!==target))
        return [name,{outcome:'unexpected_redirect'}];
      let outcome;
      if(name!=='callback'&&response.headers.has('set-cookie')){
        void response.body?.cancel().catch(()=>{});
        outcome='unsafe_public_response';
      }else{
        // Cookie *clearing* on callback rejection is allowed by the existing
        // gateway. Only the status and empty body enter the receipt.
        outcome=result(name,response,await boundedBody(response,signal));
      }
      return [name,{status:response.status,outcome}];
    }catch{return [name,{outcome:'unavailable'}];}
  }));
  const [links,readiness,page,callback,fallback]=checks.map(row=>row[1].outcome);
  const boundaryReady=links==='matched'&&readiness==='matched'&&page==='application_denied'&&
    callback==='application_denied'&&fallback==='matched';
  return {origin,checks:Object.fromEntries(checks),boundaryReady,ownerOAuthQualified:false};
}

if(process.argv[1]&&pathToFileURL(process.argv[1]).href===import.meta.url){
  const receipt=await qualifyOwnerPublic();
  console.log(JSON.stringify(receipt,null,2));
  if(!receipt.boundaryReady)process.exitCode=1;
}
