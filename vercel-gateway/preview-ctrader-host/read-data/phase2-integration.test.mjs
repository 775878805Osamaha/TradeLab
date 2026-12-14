import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtempSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {EventEmitter} from 'node:events';
import {randomBytes} from 'node:crypto';
import {CTraderGateway} from '../../ctrader.mjs';
import {createReadOnlyCTraderData} from './broker-data.mjs';
import {openHistoryJournal} from './history-journal.mjs';
import {createOwnerHistoryService} from './owner-history-service.mjs';
import {periods} from './read-market.mjs';

test('matches all 14 official trendbar enum values; calendar widths are not guessed',()=>{
 assert.deepEqual(Object.entries(periods).map(([k,v])=>[k,v[0]]),
 ['M1','M2','M3','M4','M5','M10','M15','M30','H1','H4','H12','D1','W1','MN1'].map((x,i)=>[x,i+1]));
 for(const k of ['D1','W1','MN1'])assert.equal(periods[k][1],null);
});
test('authorized owner → real transport code → SQLite checkpoint → restart → ordered history',async()=>{
 const tmp=mkdtempSync(join(tmpdir(),'tl-phase2-')),file=join(tmp,'test.db'),req=[];
 let socket,truncated=true;
 class S extends EventEmitter{
   constructor(){super();this.readyState=0;queueMicrotask(()=>{this.readyState=1;this.emit('open');});}
   send(raw,done=()=>{}){
     const {payloadType:t,payload:p,clientMsgId}=JSON.parse(raw);req.push([t,p]);done();
     const responses={2100:2101,2149:2150,2102:2103,2114:2115,2137:2138};
     if(!responses[t])throw Error('fixture_unexpected_operation');
     const row=m=>({utcTimestampInMinutes:m,low:100000,deltaOpen:1,deltaHigh:4,deltaClose:2,volume:5});
     let reply={ctidTraderAccountId:7};
     if(t===2149)reply={permissionScope:'SCOPE_VIEW',ctidTraderAccount:[{ctidTraderAccountId:7,isLive:false}]};
     if(t===2114)reply={...reply,symbol:[{symbolId:4,symbolName:'FIXTURE'}]};
     if(t===2137)reply={...reply,period:p.period,symbolId:4,hasMore:truncated,
       trendbar:truncated?[]:p.toTimestamp>=360000?[row(3),row(6)]:[row(2),row(1)]};
     queueMicrotask(()=>this.emit('message',Buffer.from(JSON.stringify({payloadType:responses[t],clientMsgId,payload:reply}))));
   }
   close(){this.readyState=3;this.emit('close');}
 }
 let currentTime=Date.now(); const clock=()=>currentTime;
 let j=openHistoryJournal(file,{now:clock});
 try {
   const upstream=new CTraderGateway('fixture','fixture',{socketFactory:()=>{socket=new S();return socket;}});
   const d=new Map(),store={read:async k=>d.get(k)??null,compareAndSet:async(k,e,n)=>{if((d.get(k)??null)!==e)return false;d.set(k,n);return true;}};
   const market=createReadOnlyCTraderData({vaultKey:randomBytes(32),store,demoOnlyGateway:upstream,clientId:'46509_fixture',
     clientSecret:'fixture',fetcher:async()=>({ok:true,json:async()=>({accessToken:'fixture-access',refreshToken:'fixture-refresh',expiresIn:3600})})});
   const grant=await market.exchangeAdmittedCode({code:'fixture',redirectUri:'https://tradelab-ctrader-preview-ro.vercel.app/auth/ctrader/preview34/callback',scope:'accounts',accountId:'7'});
   const key=randomBytes(32),make=()=>createOwnerHistoryService({authorizeOwner:async x=>x?.verifiedOwner,bindingKey:key,market,journal:j});
   let svc=make();const context={verifiedOwner:'owner'},other={verifiedOwner:'other'};
   const b=await svc.bindAfterExchange(context,grant,7);
   await assert.rejects(svc.symbols(other,b),/owner_session_mismatch/);
   assert.deepEqual(await svc.symbols(context,b),[{id:4,name:'FIXTURE'}]);
   const a={symbol:4,period:'M2',from:60000,to:360000};
   const empty=await svc.historyStep(context,b,a);assert.equal(empty.cursor,360000);assert.equal(empty.status,'broker_empty_truncated');
   currentTime=empty.retryAt;
   truncated=false;
   const first=await svc.historyStep(context,b,a);assert.equal(first.cursor,179999);
   j.close();j=openHistoryJournal(file,{now:clock});svc=make();
   const end=await svc.historyStep(context,b,a);assert.equal(end.status,'range_lower_edge_reached');
   assert.deepEqual((await svc.readClosed(context,b,a)).map(r=>r[0]),[60000,120000,180000,360000]);
   const history=req.filter(([t])=>t===2137).map(([,p])=>p);
   assert.deepEqual(history.map(p=>p.toTimestamp),[360000,360000,179999]);
   assert.ok(history.every(p=>p.period===2&&p.count===128&&!('fromTimestamp' in p)));
   assert.ok(req.every(([t])=>[2100,2149,2102,2114,2137].includes(t)));
   await assert.rejects(svc.revoke(other,b),/owner_session_mismatch/);
   assert.equal(await svc.revoke(context,b),true);
   await assert.rejects(svc.readClosed(context,b,a),/reauthorization_required/);
 }finally{socket?.close();j.close();rmSync(tmp,{recursive:true,force:true});}
});
