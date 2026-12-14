// Operator-only SQLite snapshot tooling. Use private encrypted storage.
import {createHash,timingSafeEqual} from 'node:crypto';
import {createReadStream,existsSync,fsyncSync,openSync,closeSync,lstatSync,linkSync,mkdtempSync,rmSync,chmodSync} from 'node:fs';
import {dirname,join,resolve} from 'node:path';
import {pathToFileURL} from "node:url";
import {openVerifiedHistoryVolume} from "./durable-volume.mjs";
import {backup,DatabaseSync} from 'node:sqlite';

async function digest(path) {
  const h=createHash('sha256');
  for await (const chunk of createReadStream(path)) h.update(chunk);
  return h.digest('hex');
}
function ownedRegular(path) {
  const st=lstatSync(path);
  if(!st.isFile()||st.uid!==process.getuid()||(st.mode&0o077)!==0) throw Error('history_snapshot_not_private');
}
function cleanDestination(path){
  for(const p of [path,path+'-wal',path+'-shm',path+'-journal']){
    try{lstatSync(p);throw Error('history_snapshot_destination_exists');}
    catch(e){if(e.code!=='ENOENT')throw e;}
  }
  const parent=lstatSync(dirname(path));
  if(!parent.isDirectory()||parent.uid!==process.getuid()||(parent.mode&0o022)!==0)
    throw Error('history_snapshot_destination_untrusted');
}
function syncPath(path){const fd=openSync(path,'r');try{fsyncSync(fd);}finally{closeSync(fd);}}
async function copyChecked(source,destination,{expected,restore}){
  source=resolve(source);destination=resolve(destination);
  ownedRegular(source);cleanDestination(destination);
  const work=mkdtempSync(join(dirname(destination),'.tl-snapshot-'));
  const stage=join(work,'data.sqlite');
  try{
    const input=new DatabaseSync(source,{readOnly:true});
    try{
      if(expected!==undefined){
        const actual=await digest(source);
        if(!timingSafeEqual(Buffer.from(actual,'hex'),Buffer.from(expected,'hex')))
          throw Error('history_snapshot_digest_mismatch');
      }
      await backup(input,stage);
    }finally{input.close();}
    chmodSync(stage,0o600);
    const staged=new DatabaseSync(stage);
    try{
      staged.exec('PRAGMA synchronous=FULL; PRAGMA journal_mode=DELETE;');
      const checks=staged.prepare('PRAGMA integrity_check').all();
      if(checks.length!==1||checks[0].integrity_check!=='ok'||
         staged.prepare("SELECT count(*) AS n FROM sqlite_master WHERE type='table' AND name IN ('owner_fences','runs','candles','work_windows')").get().n!==4)
        throw Error('history_snapshot_invalid');
      // A restore must never resurrect a historically revoked OAuth lease.
      if(restore)staged.exec('BEGIN IMMEDIATE; UPDATE owner_fences SET revoked=1; COMMIT;');
    }finally{staged.close();}
    syncPath(stage);
    cleanDestination(destination);
    linkSync(stage,destination); // no replacement even if another writer wins the race
    syncPath(dirname(destination));
    return {sha256:await digest(destination),freshAuthorizationRequired:restore};
  }finally{rmSync(work,{recursive:true,force:true});}
}
export const snapshotHistory=(source,destination)=>copyChecked(source,destination,{restore:false});
export function restoreHistory(source,destination,sha256){
  if(typeof sha256!=='string'||!/^[a-f0-9]{64}$/.test(sha256))throw Error('history_snapshot_digest_required');
  for(const s of ['-wal','-shm','-journal'])if(existsSync(resolve(source)+s))throw Error('history_snapshot_not_standalone');
  return copyChecked(source,destination,{expected:sha256,restore:true});
}

// Deliberately does not replace the active database. Candidate cutover needs
// operator review after a stopped service and before a new owner grant.
if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const [mode,name,hash] = process.argv.slice(2);
  if(!['backup','restore-candidate'].includes(mode)||!/^[A-Za-z0-9_-]{1,64}$/.test(name??''))
    throw Error('history_snapshot_arguments');
  const root=process.env.TL_HISTORY_VOLUME;
  const volume=openVerifiedHistoryVolume(root,{expectedMarker:process.env.TL_HISTORY_MARKER});
  volume.close();
  const dir=join(root,'backups');
  const privateDir=lstatSync(dir);
  if(!privateDir.isDirectory()||privateDir.uid!==process.getuid()||(privateDir.mode&0o077)!==0)
    throw Error('history_snapshot_directory_not_private');
  const file=join(dir,name+'.sqlite3');
  const result=mode==='backup'
    ? await snapshotHistory(join(root,'ctrader-history.sqlite3'),file)
    : await restoreHistory(file,join(root,'ctrader-history.restore.sqlite3'),hash);
  console.log(JSON.stringify(result));
}
