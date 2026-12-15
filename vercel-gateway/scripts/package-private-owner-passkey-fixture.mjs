// Build an inert offline .func without any Vercel deployment config or mounts.
import {createHash} from 'node:crypto';
import {lstatSync,mkdirSync,readdirSync,realpathSync,writeFileSync} from 'node:fs';
import {dirname,join} from 'node:path';
import {fileURLToPath} from 'node:url';
import {verifiedOwnerSource} from './package-owner-vercel.mjs';
const root=fileURLToPath(new URL('../',import.meta.url));
const entry='preview-ctrader-host/vercel/private-passkey-fixture-entry.mjs';
const sources=Object.freeze([entry,'preview-ctrader-host/read-data/owner-passkey-proof.mjs',
  'preview-ctrader-host/read-data/owner-passkey-redis.mjs',
  'scripts/owner-connect-fixture.mjs']);
const lockSha='5d65ea0e0d5e8bf17cca8979b73cbae1d2f6d4dc4723714c1e6098139fa975f9';
const assetSeal='8d1da22021ba7c6509455984da2bea40fc905d942ffa04b3667321243aac5986';
const assetCount=742;
const sha=bytes=>createHash('sha256').update(bytes).digest('hex');
function mismatch(){throw Error('private_passkey_asset_mismatch');}

export function snapshotPrivatePasskeyAssets(gateway=root){
  const base=realpathSync(gateway);
  const read=path=>verifiedOwnerSource(base,path,{npmInventory:true});
  const lock=read('package-lock.json');
  if(sha(lock)!==lockSha)mismatch();
  const paths=[];
  let inspected=0;
  function visit(path,depth){
    if(depth>18||realpathSync(join(base,path))!==join(base,path)||!lstatSync(join(base,path)).isDirectory())mismatch();
    for(const item of readdirSync(join(base,path),{withFileTypes:true})){
      if(++inspected>8000||item.isSymbolicLink())mismatch();
      const file=path+'/'+item.name;
      if(item.isDirectory()&&item.name!=='node_modules')visit(file,depth+1);
      else if(item.isFile()&&(/^[a-zA-Z0-9._-]+\.(?:js|mjs|cjs|json)$/.test(item.name)||
          /^licen[sc]e(?:\.md|\.txt)?$/i.test(item.name)))paths.push(file);
    }
  }
  for(const p of Object.keys(JSON.parse(lock).packages)){
    if(p&&p!=='node_modules/ws')visit(p,0);
  }
  if(paths.length!==assetCount)mismatch();
  const files=paths.sort().map(path=>[path,read(path)]);
  const digest=sha(JSON.stringify(files.map(([path,bytes])=>[path,sha(bytes)])));
  if(digest!==assetSeal)mismatch();
  return files;
}

export function packagePrivateOwnerPasskeyFixture(parent){
  const manifest={launcherType:'Nodejs',runtime:'nodejs22.x',handler:entry,
    shouldAddHelpers:false,maxDuration:25};
  const files=[
    ...sources.map(path=>[path,verifiedOwnerSource(root,path)]),
    ...snapshotPrivatePasskeyAssets(),
    ['.vc-config.json',JSON.stringify(manifest)+'\n'],
  ];
  mkdirSync(parent);
  const target=join(parent,'offline-owner-passkey.func');
  mkdirSync(target);
  for(const [path,bytes] of files){
    const full=join(target,path);
    mkdirSync(dirname(full),{recursive:true});
    writeFileSync(full,bytes,{flag:'wx'});
  }
  return target;
}
