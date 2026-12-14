import test from 'node:test';
import assert from 'node:assert/strict';
import {chmodSync,mkdtempSync,rmSync,existsSync} from 'node:fs';
import {join} from 'node:path';
import {tmpdir} from 'node:os';
import {openHistoryJournal} from './history-journal.mjs';
import {snapshotHistory,restoreHistory} from './history-snapshot.mjs';

test('online WAL snapshot preserves candle/cursor and restore never resurrects a lease',async()=>{
  const dir=mkdtempSync(join(tmpdir(),'tl-snapshot-test-'));
  const live=join(dir,'history.db'),snap=join(dir,'backup.db'),restored=join(dir,'restore.db');
  const source=openHistoryJournal(live,{requireLease:true});
  chmodSync(live,0o600);
  const scope={owner:'fixture-owner',account:7,symbol:42,period:'M1'};
  const lease='L'.repeat(43);
  try{
    source.bindLease({lease,owner:scope.owner,account:7,expires:Date.now()+100000});
    source.start(scope,60000,120000);
    source.commit(scope,120000,{status:'continue',nextTo:119999,uncertainGaps:[],
      candles:[{timestamp:120000,open:10,high:11,low:9,close:10,volume:1}]},{lease});
    const cursor=source.status(scope).cursor,rows=source.rows(scope,{from:60000,to:120000});
    const receipt=await snapshotHistory(live,snap);
    await assert.rejects(restoreHistory(snap,restored,'0'.repeat(64)),/digest_mismatch/);
    assert.equal(existsSync(restored),false);
    const restoredProof=await restoreHistory(snap,restored,receipt.sha256);
    assert.equal(restoredProof.freshAuthorizationRequired,true);
    await assert.rejects(restoreHistory(snap,restored,receipt.sha256),/destination_exists/);
    const copy=openHistoryJournal(restored,{requireLease:true});
    try{
      assert.equal(copy.status(scope).cursor,cursor);
      assert.deepEqual(copy.rows(scope,{from:60000,to:120000}),rows);
      assert.throws(()=>copy.assertLease(scope,lease),/history_lease_revoked/);
      assert.doesNotThrow(()=>source.assertLease(scope,lease));
    }finally{copy.close();}
  }finally{source.close();rmSync(dir,{recursive:true,force:true});}
});
