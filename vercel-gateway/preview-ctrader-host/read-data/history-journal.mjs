import {DatabaseSync} from 'node:sqlite';
import {createHash} from 'node:crypto';
const reject=code=>{throw new Error(code)};
const minute=60000;
const gapsStep=Object.freeze({M1:1,M2:2,M3:3,M4:4,M5:5,M10:10,M15:15,M30:30,H1:60,H4:240,H12:720});
const periodOk=/^(M1|M2|M3|M4|M5|M10|M15|M30|H1|H4|H12|D1|W1|MN1)$/;
const ts=n=>Number.isSafeInteger(n)&&n>0;
const validKey=s=>typeof s==='string'&&/^[a-zA-Z0-9_-]{1,100}$/.test(s);
const hash=s=>createHash('sha256').update(s).digest('hex');

// One server-owned DB on a stable volume, never ephemeral Vercel function storage.
// Caller must authorize the owner before entering this API. Scope is resolved on
// the server, never taken from a query string or candle payload.
export function openHistoryJournal(path,{now=Date.now,requireLease=false}={}){
  const db=new DatabaseSync(path);
  db.exec(`PRAGMA journal_mode=WAL; PRAGMA synchronous=FULL; PRAGMA busy_timeout=2500;
    CREATE TABLE IF NOT EXISTS runs(k TEXT PRIMARY KEY, start INTEGER NOT NULL, end INTEGER NOT NULL,
      cursor INTEGER, status TEXT NOT NULL, last_hash TEXT);
    CREATE TABLE IF NOT EXISTS candles(k TEXT NOT NULL, t INTEGER NOT NULL, payload TEXT NOT NULL,
      PRIMARY KEY(k,t));
    CREATE TABLE IF NOT EXISTS receipts(k TEXT NOT NULL, cursor INTEGER NOT NULL, next INTEGER,
      sha TEXT NOT NULL, status TEXT NOT NULL, n INTEGER NOT NULL, PRIMARY KEY(k,cursor));
    CREATE TABLE IF NOT EXISTS work_windows(k TEXT NOT NULL, start INTEGER NOT NULL, end INTEGER NOT NULL,
      cursor INTEGER, status TEXT NOT NULL, last_hash TEXT, PRIMARY KEY(k,end));
    CREATE TABLE IF NOT EXISTS history_gaps(k TEXT NOT NULL, lo INTEGER NOT NULL, hi INTEGER NOT NULL,
      reason TEXT NOT NULL, PRIMARY KEY(k,lo,hi));
    CREATE INDEX IF NOT EXISTS work_windows_pending ON work_windows(k,status,end);
    CREATE TABLE IF NOT EXISTS owner_fences(lease TEXT PRIMARY KEY, owner TEXT NOT NULL,
      account INTEGER NOT NULL, expires INTEGER NOT NULL, revoked INTEGER NOT NULL);
    CREATE TABLE IF NOT EXISTS window_retries(k TEXT NOT NULL, ending INTEGER NOT NULL,
      attempts INTEGER NOT NULL, not_before INTEGER NOT NULL, reason TEXT NOT NULL, PRIMARY KEY(k,ending));`);
  const find=db.prepare('SELECT start,end,cursor,status,last_hash FROM runs WHERE k=?');
  const nextWindow=db.prepare("SELECT w.start,w.end,w.cursor,w.status,w.last_hash FROM work_windows w LEFT JOIN window_retries r ON w.k=r.k AND w.end=r.ending WHERE w.k=? AND w.status='continue' AND (r.not_before IS NULL OR r.not_before<=?) ORDER BY w.end DESC LIMIT 1");
  const nextRetry=db.prepare("SELECT MIN(r.not_before) AS at FROM window_retries r JOIN work_windows w ON w.k=r.k AND w.end=r.ending WHERE w.k=? AND w.status='continue'");
  const retryCount=db.prepare('SELECT attempts FROM window_retries WHERE k=? AND ending=?');
  const saveRetry=db.prepare('INSERT INTO window_retries VALUES(?,?,?,?,?) ON CONFLICT(k,ending) DO UPDATE SET attempts=excluded.attempts,not_before=excluded.not_before,reason=excluded.reason');
  const dropRetry=db.prepare('DELETE FROM window_retries WHERE k=? AND ending=?');
  const blocked=db.prepare("SELECT 1 AS yes FROM work_windows WHERE k=? AND status='needs_review' LIMIT 1");
  const getFence=db.prepare('SELECT owner,account,expires,revoked FROM owner_fences WHERE lease=?');
  const atomicClose=db.prepare('UPDATE owner_fences SET revoked=1 WHERE lease=? AND owner=? AND account=? AND revoked=0');
  function assertFence(scope,lease){
    const f=getFence.get(lease);
    if(!f||f.revoked!==0||f.expires<=now()||f.owner!==scope.owner||f.account!==scope.account)
      reject('history_lease_revoked');
  }
  const windows=db.prepare('INSERT INTO work_windows VALUES(?,?,?,?,?,?)');
  const prev=db.prepare('SELECT t FROM candles WHERE k=? AND t<? ORDER BY t DESC LIMIT 1');
  const nextBar=db.prepare('SELECT t FROM candles WHERE k=? AND t>? ORDER BY t ASC LIMIT 1');
  const cleanGap=db.prepare('DELETE FROM history_gaps WHERE k=? AND lo<? AND hi>?');
  const putGap=db.prepare("INSERT OR IGNORE INTO history_gaps VALUES(?,?,?,'unclassified')");
  function statusFor(k){
    const r=find.get(k); if(!r)return r;
    const w=nextWindow.get(k,now());
    if(w)return {...r,cursor:w.cursor,status:'continue',workStart:w.start,workEnd:w.end};
    const due=nextRetry.get(k)?.at;
    if(due!=null)return {...r,cursor:null,status:'retry_deferred',retryAt:due};
    if(blocked.get(k))return {...r,cursor:null,status:'needs_review'};
    return {...r,cursor:null};
  }
  const old=db.prepare('SELECT payload FROM candles WHERE k=? AND t=?');
  const write=db.prepare('INSERT INTO candles VALUES(?,?,?)');
  const receipt=db.prepare('INSERT INTO receipts VALUES(?,?,?,?,?,?)');
  function key(scope){
    const {owner,account,symbol,period}=scope??{};
    if(!validKey(owner)||!ts(account)||!ts(symbol)||!periodOk.test(period??''))reject('bad_scope');
    return hash(JSON.stringify(['ctrader','demo',owner,account,symbol,period]));
  }
  function start(scope,from,to){
    if(!ts(from)||!ts(to)||from>to)reject('bad_range');
    const k=key(scope);
    db.exec('BEGIN IMMEDIATE');
    try{
      let r=find.get(k);
      if(!r){
        db.prepare("INSERT INTO runs VALUES(?,?,?,?,'continue',NULL)").run(k,from,to,to);
        windows.run(k,from,to,to,'continue',null);
      } else {
        // Upgrade a Phase 2 journal in place; retain its rows, receipts and exact cursor.
        if(!db.prepare('SELECT 1 AS found FROM work_windows WHERE k=? LIMIT 1').get(k))
          windows.run(k,r.start,r.end,r.cursor,r.status,r.last_hash);
        // Subtract registered windows; disjoint requests do not queue the bridge.
        const covered=db.prepare('SELECT start,end FROM work_windows WHERE k=? AND end>=? AND start<=? ORDER BY start').all(k,from,to);
        let left=from;
        for(const c of covered){
          if(left<c.start)windows.run(k,left,c.start-1,c.start-1,'continue',null);
          left=Math.max(left,c.end+1);
          if(left>to)break;
        }
        if(left<=to)windows.run(k,left,to,to,'continue',null);
        db.prepare('UPDATE runs SET start=?,end=? WHERE k=?').run(Math.min(from,r.start),Math.max(to,r.end),k);
      }
      r=statusFor(k);
      db.exec('COMMIT');
      return r;
    }catch(e){db.exec('ROLLBACK');throw e;}
  }
  function commit(scope,cursor,page,{lease}={}){
    const k=key(scope);
    if(!ts(cursor)||!page||!Array.isArray(page.candles)||page.candles.length>128)reject('invalid_page');
    if(!['continue','range_lower_edge_reached','broker_empty_unverified','broker_empty_truncated',
        'range_has_no_closed_bars','calendar_confirmation_required'].includes(page.status))reject('invalid_page_status');
    if(page.status==='continue'&&(!ts(page.nextTo)||page.nextTo>=cursor||page.candles.length<1))
      reject('cursor_not_advancing');
    const step=(gapsStep[scope.period]??0)*minute;
    if(page.status==='calendar_confirmation_required'){
      if(step||page.nextTo!==cursor)reject('invalid_calendar_cursor');
    }else if(page.status!=='continue'&&page.nextTo!==null)reject('invalid_terminal_cursor');
    if(page.status!=='continue'&&page.candles.length&&page.status!=='range_lower_edge_reached')
      reject('invalid_empty_status');
    if(!Array.isArray(page.uncertainGaps)||page.uncertainGaps.length>127||
       (!page.candles.length&&page.uncertainGaps.length))reject('invalid_gaps');
    db.exec('BEGIN IMMEDIATE');
    try{
      if(requireLease||lease!==undefined) {
        if(typeof lease!=='string')reject('history_lease_revoked');
        assertFence(scope,lease);
      }
      const r=nextWindow.get(k,now());
      if(!r||r.cursor!==cursor)reject('stale_checkpoint');
      if(r.status!=='continue')reject('run_finished');
      const retry=['broker_empty_unverified','broker_empty_truncated','calendar_confirmation_required','range_has_no_closed_bars'].includes(page.status);
      if(retry){
        const attempts=(retryCount.get(k,r.end)?.attempts??0)+1;
        const retryAt=now()+Math.min(60000,1000*2**Math.min(attempts-1,6));
        saveRetry.run(k,r.end,attempts,retryAt,page.status);
        if(attempts>=5)db.prepare("UPDATE work_windows SET status='needs_review' WHERE k=? AND end=?").run(k,r.end);
        db.exec('COMMIT');
        return {status:page.status,cursor,retryAt,needsReview:attempts>=5};
      }
      dropRetry.run(k,r.end);
      if(page.status==='continue'&&page.nextTo<r.start)reject('cursor_outside_range');
      let previous=0;
      const gaps=[];
      const rows=page.candles.map(b=>{
        if(!ts(b?.timestamp)||b.timestamp%minute!==0||b.timestamp<r.start||
           b.timestamp>cursor||b.timestamp<=previous||!Number.isSafeInteger(b.volume)||
           ![b.open,b.high,b.low,b.close].every(Number.isFinite)||b.low<=0||
           b.high<Math.max(b.open,b.close)||b.low>Math.min(b.open,b.close)||b.volume<0)
          reject('invalid_candle');
        if(previous&&step&&b.timestamp-previous>step){
          const witness=page.uncertainGaps[gaps.length];
          if(witness?.after!==previous||witness.before!==b.timestamp||
             Object.keys(witness).length!==2)reject('invalid_gaps');
          gaps.push({after:previous,before:b.timestamp});
        }
        previous=b.timestamp;
        return [b.timestamp,b.open,b.high,b.low,b.close,b.volume];
      });
      if(gaps.length!==page.uncertainGaps.length)reject('invalid_gaps');
      if(page.status==='continue'&&page.nextTo!==rows[0][0]-1)reject('cursor_not_page_edge');
      for(const row of rows){
        const payload=JSON.stringify(row),existing=old.get(k,row[0]);
        if(existing&&existing.payload!==payload)reject('conflicting_candle');
        if(!existing) {
          const timestamp=row[0];
          const prior=prev.get(k,timestamp)?.t;
          const after=nextBar.get(k,timestamp)?.t;
          cleanGap.run(k,timestamp,timestamp);
          write.run(k,timestamp,payload);
          if(step&&prior!=null&&timestamp-prior>step)putGap.run(k,prior,timestamp);
          if(step&&after!=null&&after-timestamp>step)putGap.run(k,timestamp,after);
        }
      }
      // Hash each accepted canonical payload and the source-derived gap observations.
      const digest=hash(JSON.stringify([r.last_hash,cursor,page.nextTo,page.status,rows,gaps]));
      const next=page.status==='continue'?page.nextTo:null;
      receipt.run(k,cursor,next,digest,page.status,rows.length);
      db.prepare('UPDATE work_windows SET cursor=?,status=?,last_hash=? WHERE k=? AND end=?')
        .run(next,page.status,digest,k,r.end);
      const queued=nextWindow.get(k,now());
      const effective=queued?'continue':page.status;
      const current=queued?.cursor??null;
      db.prepare('UPDATE runs SET cursor=?,status=?,last_hash=? WHERE k=?').run(current,effective,digest,k);
      db.exec('COMMIT');
      return {cursor:current,status:effective,sha256:digest};
    }catch(e){db.exec('ROLLBACK');throw e;}
  }
  return {start,commit,status:scope=>statusFor(key(scope)),
    bindLease({lease,owner,account,expires}) {
      if(typeof lease!=='string'||!/^[A-Za-z0-9_-]{43}$/.test(lease)||!validKey(owner)||!ts(account)||!ts(expires)||expires<=now())reject('bad_lease_fence');
      db.prepare('INSERT INTO owner_fences VALUES(?,?,?,?,0)').run(lease,owner,account,expires);
    },
    assertLease(scope,lease){assertFence(scope,lease);},
    revokeLease(scope,lease){
      return atomicClose.run(lease,scope.owner,scope.account).changes===1;
    },
    gaps(scope,{from,to,limit=256}){
      if(!ts(from)||!ts(to)||from>to||!ts(limit)||limit>4096)reject('bad_range');
      return db.prepare('SELECT lo,hi,reason FROM history_gaps WHERE k=? AND hi>? AND lo<? ORDER BY lo LIMIT ?')
       .all(key(scope),from,to,limit).map(x=>({...x}));
    },
    rows(scope,{from,to,limit=512}) {
      if(!ts(from)||!ts(to)||from>to||!ts(limit)||limit>4096)reject('bad_range');
      return db.prepare('SELECT payload FROM candles WHERE k=? AND t BETWEEN ? AND ? ORDER BY t LIMIT ?')
        .all(key(scope),from,to,limit).map(r=>JSON.parse(r.payload));
    },
    close:()=>db.close()};
}
