import test from 'node:test';
import assert from 'node:assert/strict';
import {EventEmitter} from 'node:events';
import {CTraderGateway} from '../../ctrader.mjs';

test('actual cTrader transport retires quote listeners and reports one loss per socket',async()=>{
 let count=0;
 class FixtureSocket extends EventEmitter {
   constructor(){super();this.readyState=0;queueMicrotask(()=>{this.readyState=1;this.emit('open');});}
   send(raw,done=()=>{}){
     const {payloadType,clientMsgId}=JSON.parse(raw);done();
     const type={2100:2101,2102:2103,2127:2128,2129:2130}[payloadType];
     assert.ok(type);
     queueMicrotask(()=>this.emit('message',Buffer.from(JSON.stringify({clientMsgId,payloadType:type,
       payload:{ctidTraderAccountId:7}}))));
   }
   quote(){this.emit('message',Buffer.from(JSON.stringify({payloadType:2131,
     payload:{ctidTraderAccountId:7,symbolId:4,bid:120000,timestamp:Date.now()}})));}
   close(){this.readyState=3;this.emit('close');}
 }
 const sockets=[];
 const gateway=new CTraderGateway('fixture','fixture',{socketFactory:()=>{const s=new FixtureSocket();sockets.push(s);return s;}});
 const demo=gateway.channel(false);
 let loses=0;
 const first=await demo.subscribeWithLifecycle(7,'fixture',4,()=>count++,()=>loses++);
 sockets[0].quote();sockets[0].close();sockets[0].emit('close');first();
 assert.equal(count,1);assert.equal(loses,1);
 const second=await demo.subscribeWithLifecycle(7,'fixture',4,()=>count++,()=>loses++);
 sockets[0].quote();sockets[1].quote();
 assert.equal(count,2);
 second();sockets[1].close();assert.equal(loses,1);
});
