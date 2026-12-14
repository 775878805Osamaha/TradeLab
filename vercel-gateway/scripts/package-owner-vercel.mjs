// Generate a prebuilt candidate only. This program cannot deploy, link a
// project, read environment files, or add HTTP endpoints for operator actions.
import {cpSync,mkdirSync,writeFileSync} from 'node:fs';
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
export function packageOwnerVercel(output){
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
    // Only the lockfile-pinned runtime dependency; no env files, deploy
    // credentials, dependency metadata for other packages, or repo contents.
    cpSync(join(gateway,'node_modules/ws'),join(dir,'node_modules/ws'),{recursive:true,dereference:true});
    writeFileSync(join(dir,'.vc-config.json'),JSON.stringify(config)+'\n');
  }
}
if(process.argv[1]&&pathToFileURL(resolve(process.argv[1])).href===import.meta.url){
  if(process.argv.length!==3)throw Error('supply a new .vercel/output directory');
  packageOwnerVercel(resolve(process.argv[2]));
}
