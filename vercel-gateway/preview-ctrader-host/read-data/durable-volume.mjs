import {readFileSync,realpathSync,lstatSync} from 'node:fs';
import {isAbsolute,join} from 'node:path';
import {openHistoryJournal} from './history-journal.mjs';

function unescapeMount(value){
  return value.replace(/\\([0-7]{3})/g,(_,octal)=>String.fromCharCode(parseInt(octal,8)));
}
export function validateMountedVolume(root,mountInfo){
  if(typeof root!=='string'||!isAbsolute(root)||root==='/'||/(^|\/)(tmp|dev|proc|sys|run)(\/|$)/.test(root))
    throw Error('history_requires_persistent_mount');
  const matching=String(mountInfo).split('\n').map(line=>line.split(' - ')).filter(x=>x.length===2)
    .map(([left,right])=>({location:unescapeMount(left.split(' ')[4]??''),
      options:left.split(' ')[5]?.split(',')??[],type:right.split(' ')[0]})).filter(m=>m.location===root);
  if(matching.length!==1||!matching[0].options.includes('rw')||
     !['ext4','xfs','btrfs','zfs'].includes(matching[0].type))
    throw Error('history_requires_persistent_mount');
}

// Production entry deliberately refuses serverless tmp or an unmounted directory.
// A mounted filesystem alone does not prove persistence across provider restarts:
// the operator still must run the host qualification under a verified volume ID.
export function openVerifiedHistoryVolume(root,{expectedMarker,env=process.env}={}){
  if(env.VERCEL==='1'||typeof expectedMarker!=='string'||!/^[A-Za-z0-9_-]{24,96}$/.test(expectedMarker))
    throw Error('history_requires_persistent_mount');
  if(typeof root!=='string'||!isAbsolute(root)||realpathSync(root)!==root||!lstatSync(root).isDirectory())
    throw Error('history_requires_persistent_mount');
  validateMountedVolume(root,readFileSync('/proc/self/mountinfo','utf8'));
  const marker=join(root,'.tradelab-history-volume');
  if(!lstatSync(marker).isFile()||readFileSync(marker,'utf8').trim()!==expectedMarker)
    throw Error('history_volume_identity');
  const file=join(root,'ctrader-history.sqlite3');
  for(const candidate of [file,file+'-wal',file+'-shm']){
    try { if(!lstatSync(candidate).isFile())throw Error('history_volume_file_type'); }
    catch(e){if(e.code!=='ENOENT')throw e;}
  }
  return openHistoryJournal(file,{requireLease:true});
}
