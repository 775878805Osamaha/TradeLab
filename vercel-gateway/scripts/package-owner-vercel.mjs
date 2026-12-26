// Generate a prebuilt candidate only. This program cannot deploy, link a
// project, read environment files, or add HTTP endpoints for operator actions.
import {closeSync,constants,fstatSync,lstatSync,mkdirSync,openSync,readFileSync,readSync,realpathSync,writeFileSync} from 'node:fs';
import {createHash} from 'node:crypto';
import {resolve,join,dirname} from 'node:path';
import {fileURLToPath,pathToFileURL} from 'node:url';
import {deploymentPaths} from '../preview-ctrader-host/vercel/owner-entry.mjs';

// Independent release inventory. A new handler route must pass its own
// security/package review before it can become a mounted Vercel function.
const auditedPaths=Object.freeze([
  '/.well-known/assetlinks.json',
  '/auth/ctrader/preview34/readiness',
  '/tradelab-preview34/ctrader-return',
  '/auth/ctrader/preview34/data-start',
  '/auth/ctrader/preview34/callback',
  '/auth/ctrader/preview34/data-redeem',
  '/v1/owner-read/symbols',
  '/v1/owner-read/ticket',
  '/v1/owner-read/history',
  '/v1/owner-read/session',
  '/v1/owner-read/snapshot',
  '/v1/owner-read/session/revoke',
]);
export function assertAuditedOwnerPaths(paths){
  const unique=new Set(paths);
  if(paths.length!==auditedPaths.length||unique.size!==auditedPaths.length||
     auditedPaths.some(path=>!unique.has(path)))throw Error('owner_public_route_inventory_mismatch');
}

const gateway=fileURLToPath(new URL('../',import.meta.url));
const included=[
  'ctrader.mjs','ctrader-preview-oauth.mjs','session.mjs',
  'preview-ctrader-host/host.mjs',
  'preview-ctrader-host/vercel/readonly.mjs',
  'preview-ctrader-host/vercel/owner-entry.mjs',
  'preview-ctrader-host/vercel/owner-runtime.mjs',
  ...['broker-data','durable-owner-admission','foreground-http','foreground-read-tickets',
    'foreground-vercel','owner-data-callback','owner-data-handoff','owner-data-http',
    'owner-data-invitation','owner-data-router','owner-data-start','owner-foreground-runtime',
    'read-lease','read-market','spot-stream','spot-observation'].map(name=>
      'preview-ctrader-host/read-data/'+name+'.mjs'),
];
const config={launcherType:'Nodejs',runtime:'nodejs22.x',handler:'preview-ctrader-host/vercel/owner-entry.mjs',
  shouldAddHelpers:false,maxDuration:25};
const npmLock=JSON.parse(readFileSync(join(gateway,'package-lock.json'),'utf8'));
const wsLock=JSON.parse(readFileSync(join(gateway,'scripts/owner-ws-runtime.lock.json'),'utf8'));

// Freeze a finite inventory of regular files from the exact npm archive.
// No local symlinks or files not in the reviewed inventory enter the package.
export function verifiedWsRuntime(root){
  const locked=npmLock.packages['node_modules/ws'];
  if(locked.version!==wsLock.version||locked.integrity!==wsLock.integrity||
     !lstatSync(root).isDirectory()||!lstatSync(join(root,'lib')).isDirectory())
    throw Error('ws_release_inventory_mismatch');
  return Object.entries(wsLock.sha256).map(([path,expected])=>{
    const full=join(root,path);
    if(!lstatSync(full).isFile())throw Error('ws_release_inventory_mismatch');
    const bytes=readFileSync(full);
    if(createHash('sha256').update(bytes).digest('hex')!==expected)
      throw Error('ws_release_inventory_mismatch');
    return [path,bytes];
  });
}
// Snapshot only bounded regular files from the reviewed gateway inventory.
// Refuse both leaf and ancestor links; every function gets identical bytes.
export function verifiedOwnerSource(root,path,{npmInventory=false}={}){
  const illegal=()=>{throw Error('owner_source_inventory_mismatch');};
  if(typeof path!=='string'||!path.split('/').every(part=>
    (npmInventory ? /^@?[A-Za-z0-9_.-]+$/ : /^[A-Za-z0-9_.-]+$/).test(part)&&part!=='.'&&part!=='..'))illegal();
  const base=realpathSync(root),target=join(base,path);
  if(!lstatSync(target).isFile()||realpathSync(target)!==target)illegal();
  const fd=openSync(target,constants.O_RDONLY|constants.O_NOFOLLOW|constants.O_NONBLOCK);
  try{
    const before=fstatSync(fd,{bigint:true});
    if(!before.isFile()||(!npmInventory&&before.size===0n)||before.size>1048576n)illegal();
    const bytes=Buffer.alloc(Number(before.size)+1);
    let used=0;
    while(used<bytes.length){
      const n=readSync(fd,bytes,used,bytes.length-used,null);
      if(n===0)break;
      used+=n;
    }
    const after=fstatSync(fd,{bigint:true}),current=lstatSync(target,{bigint:true});
    if(BigInt(used)!==before.size||after.size!==before.size||
      after.mtimeNs!==before.mtimeNs||after.ctimeNs!==before.ctimeNs||
      current.dev!==before.dev||current.ino!==before.ino||
      !current.isFile()||realpathSync(target)!==target)illegal();
    return bytes.subarray(0,used);
  }finally{closeSync(fd);}
}
export function packageOwnerVercel(output){
  assertAuditedOwnerPaths(deploymentPaths);
  const ws=verifiedWsRuntime(join(gateway,'node_modules/ws'));
  const sources=included.map(path=>[path,verifiedOwnerSource(gateway,path)]);
  // Refuse to merge with a prior output, which might contain other routes.
  mkdirSync(output);
  const funcs=join(output,'functions');
  mkdirSync(funcs);
  writeFileSync(join(output,'config.json'),JSON.stringify({version:3,routes:[{handle:'filesystem'}]})+'\n');
  for(const path of deploymentPaths){
    const dir=join(funcs,path.slice(1)+'.func');
    mkdirSync(dir,{recursive:true});
    for(const [file,bytes] of sources){
      const target=join(dir,file);
      mkdirSync(dirname(target),{recursive:true});
      writeFileSync(target,bytes,{flag:'wx'});
    }
    for(const [path,bytes] of ws){
      const target=join(dir,'node_modules/ws',path);
      mkdirSync(dirname(target),{recursive:true});
      writeFileSync(target,bytes,{flag:'wx'});
    }
    writeFileSync(join(dir,'.vc-config.json'),JSON.stringify(config)+'\n');
  }
}
if(process.argv[1]&&pathToFileURL(resolve(process.argv[1])).href===import.meta.url){
  if(process.argv.length!==3)throw Error('supply a new .vercel/output directory');
  packageOwnerVercel(resolve(process.argv[2]));
}
