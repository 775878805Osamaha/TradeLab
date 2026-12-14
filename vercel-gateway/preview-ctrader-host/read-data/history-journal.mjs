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
export function openHistoryJournal(path){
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
    CREATE INDEX IF NOT EXISTS work_windows_pending ON work_windows(k,status,end);`);
  const find=db.prepare('SELECT start,end,cursor,status,last_hash FROM runs WHERE k=?');
  const nextWindow=db.prepare("SELECT start,end,cursor,status,last_hash FROM work_windows WHERE k=? AND status='continue' ORDER BY end DESC LIMIT 1");
  const windows=db.prepare('INSERT INTO work_windows VALUES(?,?,?,?,?,?)');
  const prev=db.prepare('SELECT t FROM candles WHERE k=? AND t<? ORDER BY t DESC LIMIT 1');
  const nextBar=db.prepare('SELECT t FROM candles WHERE k=? AND t>? ORDER BY t ASC LIMIT 1');
  const cleanGap=db.prepare('DELETE FROM history_gaps WHERE k=? AND lo<? AND hi>?');
  const putGap=db.prepare("INSERT OR IGNORE INTO history_gaps VALUES(?,?,?,'unclassified')");
  function statusFor(k){
    const r=find.get(k); if(!r)return r;
    const w=nextWindow.get(k);
    return w?{...r,cursor:w.cursor,status:'continue',workStart:w.start,workEnd:w.end}:r;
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
        if(to<r.start||from>r.end)reject('disjoint_history_range');
        // Only missing lower and upper intervals are queued. Existing work, including
        // a partial cursor, remains intact; a window never moves a cursor forward.
        if(from<r.start)windows.run(k,from,r.start-1,r.start-1,'continue',null);
        if(to>r.end)windows.run(k,r.end+1,to,to,'continue',null);
        db.prepare('UPDATE runs SET start=?,end=? WHERE k=?').run(Math.min(from,r.start),Math.max(to,r.end),k);
      }
      r=statusFor(k);
      db.exec('COMMIT');
      return r;
    }catch(e){db.exec('ROLLBACK');throw e;}
  }
  function commit(scope,cursor,page){
    const k=key(scope);
    if(!ts(cursor)||!page||!Array.isArray(page.candles)||page.candles.length>128)reject('invalid_page');
    if(!['continue','range_lower_edge_reached','broker_empty_unverified','broker_empty_truncated',
        'range_has_no_closed_bars','calendar_confirmation_required'].includes(page.status))reject('invalid_page_status');
    if(page.status==='continue'&&(!ts(page.nextTo)||page.nextTo>=cursor||page.candles.length<1))
      reject('cursor_not_advancing');
    if(page.status!=='continue'&&page.candles.length&&page.status!=='range_lower_edge_reached')
      reject('invalid_empty_status');
    if(!Array.isArray(page.uncertainGaps)||page.uncertainGaps.length>127)reject('invalid_gaps');
    db.exec('BEGIN IMMEDIATE');
    try{
      const r=nextWindow.get(k);
      if(!r||r.cursor!==cursor)reject('stale_checkpoint');
      if(r.status!=='continue')reject('run_finished');
      const retry=['broker_empty_unverified','broker_empty_truncated','calendar_confirmation_required','range_has_no_closed_bars'].includes(page.status);
      if(retry){db.exec('ROLLBACK');return {status:page.status,cursor};}
      if(page.status==='continue'&&page.nextTo<r.start)reject('cursor_outside_range');
      let previous=0;
      const rows=page.candles.map(b=>{
        if(!ts(b.timestamp)||b.timestamp<r.start||b.timestamp>cursor||b.timestamp<=previous||
           ![b.open,b.high,b.low,b.close,b.volume].every(Number.isFinite)||b.low<=0||
           b.high<Math.max(b.open,b.close)||b.low>Math.min(b.open,b.close)||b.volume<0)
          reject('invalid_candle');
        previous=b.timestamp;
        return [b.timestamp,b.open,b.high,b.low,b.close,b.volume];
      });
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
          const step=(gapsStep[scope.period]??0)*minute;
          if(step&&prior!=null&&timestamp-prior>step)putGap.run(k,prior,timestamp);
          if(step&&after!=null&&after-timestamp>step)putGap.run(k,timestamp,after);
        }
      }
      // Hash each accepted canonical payload and the source-derived gap observations.
      const digest=hash(JSON.stringify([r.last_hash,cursor,page.nextTo,page.status,rows,page.uncertainGaps]));
      const next=page.status==='continue'?page.nextTo:null;
      receipt.run(k,cursor,next,digest,page.status,rows.length);
      db.prepare('UPDATE work_windows SET cursor=?,status=?,last_hash=? WHERE k=? AND end=?')
        .run(next,page.status,digest,k,r.end);
      const queued=nextWindow.get(k);
      const effective=queued?'continue':page.status;
      const current=queued?.cursor??null;
      db.prepare('UPDATE runs SET cursor=?,status=?,last_hash=? WHERE k=?').run(current,effective,digest,k);
      db.exec('COMMIT');
      return {cursor:current,status:effective,sha256:digest};
    }catch(e){db.exec('ROLLBACK');throw e;}
  }
  return {start,commit,status:scope=>statusFor(key(scope)),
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
