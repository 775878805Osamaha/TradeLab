import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtempSync,rmSync} from 'node:fs';
import {spawnSync} from 'node:child_process';
import {join} from 'node:path';
import {tmpdir} from 'node:os';
import {openHistoryJournal} from './history-journal.mjs';
import {createOwnerHistoryService} from './owner-history-service.mjs';
import {randomBytes} from 'node:crypto';
const scope={owner:'demo-owner',account:7,symbol:4,period:'M1'};
const row=t=>({timestamp:t,open:10,high:12,low:9,close:11,volume:1});
const page=(times,nextTo=null)=>({candles:times.map(row),nextTo,uncertainGaps:[],
 status:nextTo===null?'range_lower_edge_reached':'continue'});
test('partial range expands both ways, preserves old cursor and persists cross-page gaps',()=>{
 const dir=mkdtempSync(join(tmpdir(),'tl-phase3-')),f=join(dir,'candles.db');
 let db=openHistoryJournal(f);
 try{
   db.start(scope,120000,360000);
   db.commit(scope,360000,page([300000,360000],299999));
   db.close();
   const moduleUrl=new URL('./history-journal.mjs',import.meta.url).href;
   const worker=spawnSync(process.execPath,['--input-type=module','-e',
     `import {openHistoryJournal} from ${JSON.stringify(moduleUrl)}; const db=openHistoryJournal(process.argv[1]);db.start(${JSON.stringify(scope)},60000,480000);process.exit(0)`,f],{encoding:'utf8'});
   assert.equal(worker.status,0,worker.stderr);
   db=openHistoryJournal(f);
   assert.equal(db.status(scope).cursor,480000);
   assert.throws(()=>db.commit(scope,299999,page([120000])),/stale_checkpoint/);
   db.commit(scope,480000,page([420000,480000]));
   assert.equal(db.status(scope).cursor,299999);
   const s2={...scope,symbol:5,period:'M5'};
   db.start(s2,60000,300000);db.commit(s2,300000,page([300000]));
   db.commit(scope,299999,page([120000,180000]));
   assert.equal(db.status(scope).cursor,119999);
   db.commit(scope,119999,page([60000]));
   assert.deepEqual(db.rows(scope,{from:60000,to:480000}).map(r=>r[0]),
    [60000,120000,180000,300000,360000,420000,480000]);
   assert.deepEqual(db.gaps(scope,{from:60000,to:480000}),[{lo:180000,hi:300000,reason:'unclassified'}]);
   assert.deepEqual(db.gaps(s2,{from:60000,to:480000}),[]);
 }finally{db.close();rmSync(dir,{recursive:true,force:true});}
});
test('rollback and uncertainty preserve checkpoint; no page or asserted close committed',()=>{
 const dir=mkdtempSync(join(tmpdir(),'tl-phase3-'));let time=Date.now();const db=openHistoryJournal(join(dir,'candles.db'),{now:()=>time});
 try{
   db.start(scope,60000,180000);
   assert.throws(()=>db.commit(scope,180000,{...page([120000,180000]),
     candles:[row(120000),{...row(180000),low:15}]}),/invalid_candle/);
   assert.equal(db.status(scope).cursor,180000);
   assert.deepEqual(db.rows(scope,{from:60000,to:180000}),[]);
   const retry=db.commit(scope,180000,{...page([]),status:'broker_empty_truncated'});assert.equal(retry.cursor,180000);time=retry.retryAt;
   assert.equal(db.commit(scope,180000,{...page([]),status:'range_has_no_closed_bars'}).cursor,180000);
 }finally{db.close();rmSync(dir,{recursive:true,force:true});}
});

test('interrupted subprocess rolls back both candle and cursor changes',()=>{
 const d=mkdtempSync(join(tmpdir(),'tl-phase3-kill-')),f=join(d,'test.db');
 let db=openHistoryJournal(f);
 try{
   db.start(scope,60000,120000);db.close();
   const worker=spawnSync(process.execPath,['--input-type=module','-e',`
     import {DatabaseSync} from 'node:sqlite';
     const db=new DatabaseSync(process.argv[1]);
     db.exec('BEGIN IMMEDIATE; UPDATE runs SET cursor=1; UPDATE work_windows SET cursor=1;');
     db.exec("INSERT INTO candles SELECT k,60000,'[60000,10,11,9,10,1]' FROM runs");
     process.kill(process.pid,'SIGKILL');
   `,f],{encoding:'utf8'});
   assert.equal(worker.signal,'SIGKILL',worker.stderr);
   db=openHistoryJournal(f);
   assert.equal(db.status(scope).cursor,120000);
   assert.deepEqual(db.rows(scope,{from:60000,to:120000}),[]);
   db.commit(scope,120000,page([60000,120000]));
 }finally{db.close();rmSync(d,{recursive:true,force:true});}
});

test('a broker response after owner revocation cannot advance checkpoint',async()=>{
 const dir=mkdtempSync(join(tmpdir(),'tl-phase3-revoke-')),db=openHistoryJournal(join(dir,'test.db'));
 try{
   let revoked=false,reply,startRead;
   const pending=new Promise(r=>{reply=r;}),started=new Promise(r=>{startRead=r;});
   const service=createOwnerHistoryService({authorizeOwner:async c=>c?.owner,bindingKey:randomBytes(32),journal:db,
     market:{historyPage:async()=>{startRead();return pending;},
       assertSessionActive:async()=>{if(revoked)throw Error('reauthorization_required');},
       revokeSession:async()=>{revoked=true;return true;}}});
   const ctx={owner:scope.owner},binding=await service.bindAfterExchange(ctx,{sessionId:'A'.repeat(43),expires:Date.now()+20000},7);
   const request={symbol:4,period:'M1',from:60000,to:120000};
   const step=service.historyStep(ctx,binding,request);await started;await service.revoke(ctx,binding);
   reply(page([60000,120000]));
   await assert.rejects(step,/reauthorization_required/);
   assert.equal(db.status(scope).cursor,120000);
   assert.deepEqual(db.rows(scope,{from:60000,to:120000}),[]);
 }finally{db.close();rmSync(dir,{recursive:true,force:true});}
});

test('cancel during the post-broker lease check preserves the checkpoint for an exact retry',async()=>{
 const dir=mkdtempSync(join(tmpdir(),'tl-phase3-post-cancel-')),db=openHistoryJournal(join(dir,'test.db'));
 try{
   const abort=new AbortController();
   let started,checked,reads=0;
   const entering=new Promise(r=>{started=r;}),pending=new Promise(r=>{checked=r;});
   const service=createOwnerHistoryService({authorizeOwner:async c=>c?.owner,bindingKey:randomBytes(32),journal:db,
     market:{historyPage:async (_lease,request)=>{
         reads++;assert.equal(request.to,120000);return page([60000,120000]);
       },
       assertSessionActive:async()=>{if(reads===1){started();await pending;}},
     }});
   const ctx={owner:scope.owner},binding=await service.bindAfterExchange(ctx,{sessionId:'A'.repeat(43),expires:Date.now()+20000},7);
   const request={symbol:4,period:'M1',from:60000,to:120000};
   const first=service.historyStep(ctx,binding,request,abort.signal);
   await entering;abort.abort();checked();
   await assert.rejects(first,{name:'AbortError'});
   assert.equal(db.status(scope).cursor,120000);
   assert.deepEqual(db.rows(scope,{from:60000,to:120000}),[]);
   assert.equal((await service.historyStep(ctx,binding,request)).cursor,null);
   assert.equal(reads,2);
   assert.deepEqual(db.rows(scope,{from:60000,to:120000}).map(r=>r[0]),[60000,120000]);
 }finally{db.close();rmSync(dir,{recursive:true,force:true});}
});

test('durable journal accepts only exact closed candle and intra-page gap witnesses',()=>{
 const dir=mkdtempSync(join(tmpdir(),'tl-phase3-canonical-')),db=openHistoryJournal(join(dir,'test.db'));
 try{
   db.start(scope,60000,240000);
   const exact={...page([60000,180000]),uncertainGaps:[{after:60000,before:180000}]};
   for(const [bad,reason] of [
     [{...exact,uncertainGaps:[]},/invalid_gaps/],
     [{...exact,uncertainGaps:[{after:60000,before:240000}]},/invalid_gaps/],
     [{...exact,uncertainGaps:[{...exact.uncertainGaps[0],extraneous:true}]},/invalid_gaps/],
     [{...exact,nextTo:120000},/invalid_terminal_cursor/],
     [{...page([120001])},/invalid_candle/],
     [{...page([120000]),candles:[{...row(120000),volume:0.25}]},/invalid_candle/],
     [{...page([]),status:'calendar_confirmation_required',nextTo:240000},/invalid_calendar_cursor/],
   ]){
     assert.throws(()=>db.commit(scope,240000,bad),reason);
     assert.equal(db.status(scope).cursor,240000);
     assert.deepEqual(db.rows(scope,{from:60000,to:240000}),[]);
   }
   const accepted=db.commit(scope,240000,exact);
   assert.equal(accepted.cursor,null);
   assert.deepEqual(db.gaps(scope,{from:60000,to:240000}),[{lo:60000,hi:180000,reason:'unclassified'}]);
   assert.deepEqual(db.rows(scope,{from:60000,to:240000}).map(r=>r[0]),[60000,180000]);
 }finally{db.close();rmSync(dir,{recursive:true,force:true});}
});

test('missing broker calendar retains its exact cursor without closed rows',()=>{
 const dir=mkdtempSync(join(tmpdir(),'tl-phase3-calendar-')),db=openHistoryJournal(join(dir,'test.db'));
 const monthly={...scope,period:'MN1'};
 try{
   db.start(monthly,60000,240000);
   const waiting={...page([]),status:'calendar_confirmation_required',nextTo:240000};
   assert.throws(()=>db.commit(monthly,240000,{...waiting,nextTo:239999}),/invalid_calendar_cursor/);
   assert.equal(db.status(monthly).cursor,240000);
   const deferred=db.commit(monthly,240000,waiting);
   assert.equal(deferred.cursor,240000);
   assert.equal(deferred.status,'calendar_confirmation_required');
   assert.equal(db.status(monthly).status,'retry_deferred');
   assert.deepEqual(db.rows(monthly,{from:60000,to:240000}),[]);
 }finally{db.close();rmSync(dir,{recursive:true,force:true});}
});
