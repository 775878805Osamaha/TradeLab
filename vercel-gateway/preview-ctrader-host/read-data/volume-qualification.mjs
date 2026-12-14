// No OAuth, market credentials, or HTTP listener. Invoke in two deployments.
import {createHash,timingSafeEqual} from 'node:crypto';
import {lstatSync} from 'node:fs';
import {join} from 'node:path';
import {pathToFileURL} from 'node:url';
import {DatabaseSync} from 'node:sqlite';
import {openVerifiedHistoryVolume} from './durable-volume.mjs';

export function checkRestartWitness(path, mode, challenge) {
  if (!['write','verify'].includes(mode) || typeof challenge !== 'string' ||
      !/^[A-Za-z0-9_-]{32,96}$/.test(challenge)) throw Error('history_probe_arguments');
  const expected = createHash('sha256').update('TradeLab-Volume-v1\0').update(challenge).digest();
  for (const file of [path,path+'-wal',path+'-shm']) {
    try { if (!lstatSync(file).isFile()) throw Error('unsafe_probe_file'); }
    catch (e) { if (e.code !== 'ENOENT') throw e; }
  }
  const db = new DatabaseSync(path, {readOnly:mode === 'verify'});
  try {
    if (mode === 'write') {
      if (db.prepare('PRAGMA journal_mode=WAL').get().journal_mode !== 'wal') throw Error('history_wal_required');
      db.exec('PRAGMA synchronous=FULL; CREATE TABLE IF NOT EXISTS witness (id INTEGER PRIMARY KEY CHECK(id=1), digest BLOB NOT NULL)');
      db.prepare('INSERT INTO witness VALUES (1,?) ON CONFLICT(id) DO UPDATE SET digest=excluded.digest').run(expected);
    } else {
      const raw = db.prepare('SELECT digest FROM witness WHERE id=1').get()?.digest;
      if (!(raw instanceof Uint8Array) || raw.length !== expected.length ||
          !timingSafeEqual(raw,expected)) throw Error('history_restart_witness_mismatch');
    }
    return {mode,passed:true,oauthAttempted:false};
  } finally { db.close(); }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const root = process.env.TL_HISTORY_VOLUME;
  const journal = openVerifiedHistoryVolume(root,{expectedMarker:process.env.TL_HISTORY_MARKER});
  journal.close();
  console.log(JSON.stringify(checkRestartWitness(join(root,'qualification.sqlite3'),
      process.argv[2],process.env.TL_HISTORY_RESTART_CHALLENGE)));
}
