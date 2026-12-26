// Build an inert offline .func without any Vercel deployment config or mounts.
import {createHash} from 'node:crypto';
import {lstatSync,mkdirSync,opendirSync,readdirSync,realpathSync,writeFileSync} from 'node:fs';
import {dirname,join,resolve} from 'node:path';
import {fileURLToPath} from 'node:url';
import {verifiedOwnerSource} from './package-owner-vercel.mjs';
const root=fileURLToPath(new URL('../',import.meta.url));
const entry='preview-ctrader-host/vercel/private-passkey-fixture-entry.mjs';
const sources=Object.freeze([entry,'preview-ctrader-host/read-data/owner-passkey-proof.mjs',
  'preview-ctrader-host/read-data/owner-passkey-redis.mjs',
  'scripts/owner-connect-fixture.mjs',
  'preview-ctrader-host/read-data/owner-connect-transport.mjs']);
// EP40 declares three already-locked ASN.1 dependencies directly. The SDK
// file count, byte seal and runtime allowlist remain unchanged.
const lockSha='28ed80b5ad86c66ebca7a5017e3bcc76f0b70e221065bcb6919b4a5354a84e8a';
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

function expectedFiles(){
  const manifest={launcherType:'Nodejs',runtime:'nodejs22.x',handler:entry,
    shouldAddHelpers:false,maxDuration:25};
  return [
    ...sources.map(path=>[path,verifiedOwnerSource(root,path)]),
    ...snapshotPrivatePasskeyAssets(),
    ['.vc-config.json',JSON.stringify(manifest)+'\n'],
  ];
}

// Re-check a retained local artifact against the pinned package and this
// source checkout; never infer its integrity from a receipt it supplied.
function checkOutput(parent,files){
  const fail=()=>{throw Error('private_passkey_output_mismatch');};
  const base=resolve(parent);
  const name='offline-owner-passkey.func';
  if(realpathSync(base)!==base)fail();
  const top=opendirSync(base);
  try{if(top.readSync()?.name!==name||top.readSync()!==null)fail();}
  finally{top.closeSync();}
  verifySealedOutput(join(base,name),files);
}
export function verifySealedOutput(target,files){
  target=resolve(target);
  const fail=()=>{throw Error('private_passkey_output_mismatch');};
  if(!lstatSync(target).isDirectory()||realpathSync(target)!==target)fail();
  const expected=new Map(files.map(([path,bytes])=>[path,sha(bytes)]));
  const directories=new Set();
  for(const path of expected.keys()){
    for(let branch=dirname(path);branch!=='.';branch=dirname(branch))directories.add(branch);
  }
  function visit(branch){
    const dir=opendirSync(join(target,branch));
    try{
      for(let item; (item=dir.readSync())!==null;){
        const path=branch?branch+'/'+item.name:item.name;
        if(item.isDirectory()&&directories.delete(path))visit(path);
        else if(item.isFile()&&expected.has(path)){
          if(sha(verifiedOwnerSource(target,path,{npmInventory:true}))!==expected.get(path))fail();
          expected.delete(path);
        }else fail();
      }
    }finally{dir.closeSync();}
  }
  visit('');
  if(expected.size||directories.size)fail();
}
export function verifyPrivateOwnerPasskeyFixture(parent){
  checkOutput(parent,expectedFiles());
}

export function packagePrivateOwnerPasskeyFixture(parent){
  const files=expectedFiles();
  mkdirSync(parent);
  const target=join(parent,'offline-owner-passkey.func');
  mkdirSync(target);
  for(const [path,bytes] of files){
    const full=join(target,path);
    mkdirSync(dirname(full),{recursive:true});
    writeFileSync(full,bytes,{flag:'wx'});
  }
  checkOutput(parent,files);
  return target;
}
