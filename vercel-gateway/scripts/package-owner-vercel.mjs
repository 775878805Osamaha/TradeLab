// Generate a prebuilt candidate only. This program cannot deploy, link a
// project, read environment files, or add HTTP endpoints for operator actions.
import {cpSync,lstatSync,mkdirSync,readFileSync,writeFileSync} from 'node:fs';
import {createHash} from 'node:crypto';
import {resolve,join,dirname} from 'node:path';
import {fileURLToPath,pathToFileURL} from 'node:url';
import {deploymentPaths} from '../preview-ctrader-host/vercel/owner-entry.mjs';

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
export function packageOwnerVercel(output){
  const ws=verifiedWsRuntime(join(gateway,'node_modules/ws'));
  // Refuse to merge with a prior output, which might contain other routes.
  mkdirSync(output);
  const funcs=join(output,'functions');
  mkdirSync(funcs);
  writeFileSync(join(output,'config.json'),JSON.stringify({version:3,routes:[{handle:'filesystem'}]})+'\n');
  for(const path of deploymentPaths){
    const dir=join(funcs,path.slice(1)+'.func');
    mkdirSync(dir,{recursive:true});
    for(const file of included){
      const target=join(dir,file);
      mkdirSync(dirname(target),{recursive:true});
      cpSync(join(gateway,file),target);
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
