// Offline custody software only: never publish this as a .func or mount HTTP.
import {lstatSync,mkdirSync,writeFileSync} from 'node:fs';
import {dirname,join} from 'node:path';
import {fileURLToPath} from 'node:url';
import {verifiedOwnerSource} from './package-owner-vercel.mjs';
import {snapshotPrivatePasskeyAssets,verifySealedOutput} from './package-private-owner-passkey-fixture.mjs';

const gateway=fileURLToPath(new URL('../',import.meta.url));
const sources=Object.freeze([
  'scripts/owner-passkey-enroll.mjs',
  'scripts/owner-passkey-enroll-store.mjs',
  'scripts/owner-passkey-custody.mjs',
  'preview-ctrader-host/read-data/owner-passkey-proof.mjs',
]);

function expectedFiles(){
  // Snapshot all inputs before opening any output, without reading config/env.
  return [
    ...sources.map(path=>[path,verifiedOwnerSource(gateway,path)]),
    ...snapshotPrivatePasskeyAssets(gateway),
  ];
}
function verify(target,files){
  const stat=lstatSync(target);
  if(!stat.isDirectory()||stat.uid!==process.getuid()||(stat.mode&0o7777)!==0o700)
    throw Error('private_operator_output_permissions');
  verifySealedOutput(target,files);
}
export function verifyPrivateOwnerOperator(target){
  verify(target,expectedFiles());
}
export function packagePrivateOwnerOperator(target){
  const files=expectedFiles();
  mkdirSync(target,{mode:0o700});
  for(const [path,bytes] of files){
    const file=join(target,path);
    mkdirSync(dirname(file),{recursive:true});
    writeFileSync(file,bytes,{flag:'wx'});
  }
  verify(target,files);
}
