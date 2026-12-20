// Offline, exact route evidence. No credentials, requests or deployments.
// Input is a sanitized inventory (routes and built files, never source bodies).
import {readFileSync} from 'node:fs';
import {pathToFileURL} from 'node:url';

const base='/auth/ctrader/preview34/owner-connect';
const required=Object.freeze([base,base+'/readiness',base+'/options',base+'/verify',
  '/auth/ctrader/preview34/callback','/tradelab-preview34/ctrader-return',
  '/.well-known/assetlinks.json']);
const identifier=/^\/[a-zA-Z0-9._/-]+$/;
const literal=path=>typeof path==='string'&&identifier.test(path)&&
  path.slice(1).split('/').every(part=>part&&part!=='.'&&part!=='..');
const unique=(a,max)=>Array.isArray(a)&&a.length<=max&&new Set(a).size===a.length;
export function qualifyOwnerRouteInventory(input){
  const {complete,format,functions,rewrites=[]}=input??{};
  if(complete!==true||!['prebuilt','vercel-output'].includes(format)||
      !unique(functions,256)||!functions.every(literal)||
      !Array.isArray(rewrites)||rewrites.length>256||
      (format==='prebuilt'&&rewrites.length!==0))
    throw Error('incomplete_or_unsupported_route_inventory');
  const mappings=new Map();
  for(const rewrite of rewrites){
    const source=rewrite?.source,dest=rewrite?.destination;
    // Guarded endpoints require exact routes: wildcard and parameter rules
    // cannot prove which handler runs and must not be counted as evidence.
    if(typeof source!=='string'||typeof dest!=='string')
      throw Error('invalid_rewrite_inventory');
    if(!literal(source))continue;
    const target=dest.split('?')[0];
    if(!literal(target)||mappings.has(source))throw Error('ambiguous_rewrite_inventory');
    mappings.set(source,target);
  }
  const emitted=new Set(functions);
  const checks=Object.fromEntries(required.map(path=>{
    const target=mappings.get(path)??path;
    const outcome=emitted.has(target)?'function_present':
      mappings.has(path)?'rewrite_target_missing':'missing';
    return [path,outcome];
  }));
  return {checks,requiredRoutesPresent:Object.values(checks).every(x=>x==='function_present'),
    runtimeQualified:false,ownerOAuthQualified:false};
}
if(process.argv[1]&&pathToFileURL(process.argv[1]).href===import.meta.url){
  if(process.argv.length!==3)throw Error('supply one complete sanitized route inventory');
  const receipt=qualifyOwnerRouteInventory(JSON.parse(readFileSync(process.argv[2],'utf8')));
  console.log(JSON.stringify(receipt,null,2));
  if(!receipt.requiredRoutesPresent)process.exitCode=1;
}
