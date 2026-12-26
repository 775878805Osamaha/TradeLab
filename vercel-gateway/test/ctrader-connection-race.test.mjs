import test from 'node:test';
import assert from 'node:assert/strict';
import { EventEmitter } from 'node:events';
import { CTraderGateway } from '../ctrader.mjs';

/** In-memory cTrader proxy that refuses account-list requests before app auth. */
class FakeBrokerSocket extends EventEmitter {
  constructor({rejectSubscribe=false,accountAuthError}={}) {
    super();
    this.readyState=0;
    this.appAuthed=false;
    this.packets=[];
    this.rejectSubscribe=rejectSubscribe;
    this.accountAuthError=accountAuthError;
    queueMicrotask(()=>{this.readyState=1;this.emit('open');});
  }
  send(data,cb=()=>{}) {
    const packet=JSON.parse(data);
    this.packets.push(packet.payloadType);
    cb();
    const respond=(type,payload={})=>this.emit('message',Buffer.from(JSON.stringify({
      clientMsgId:packet.clientMsgId,payloadType:type,payload
    })));
    if(packet.payloadType===2100) {
      setTimeout(()=>{this.appAuthed=true;respond(2101);},40);
    } else if(packet.payloadType===2149) {
      queueMicrotask(()=>{
        if(!this.appAuthed)respond(2142,{errorCode:'CH_CLIENT_NOT_AUTHENTICATED'});
        else respond(2150,{permissionScope:0,ctidTraderAccount:[]});
      });
    } else if(packet.payloadType===2102) {
      setTimeout(()=>this.accountAuthError
        ?respond(2142,{errorCode:this.accountAuthError})
        :respond(2103,{ctidTraderAccountId:packet.payload.ctidTraderAccountId}),15);
    } else if(packet.payloadType===2114) {
      queueMicrotask(()=>respond(2115,{
        ctidTraderAccountId:this.symbolAccountOverride??packet.payload.ctidTraderAccountId,
        symbol:this.symbolPayloadOverride??[{symbolName:'XAUUSD',symbolId:987}],
      }));
    } else if(packet.payloadType===2137) {
      // A broker trendbar response must identify the authorized account,
      // selected symbol and requested period, not just contain plausible OHLC.
      queueMicrotask(()=>respond(2138,{
        ctidTraderAccountId:packet.payload.ctidTraderAccountId,
        symbolId:packet.payload.symbolId,
        period:packet.payload.period,
        trendbar:[{utcTimestampInMinutes:300,low:400000000}],
      }));
    } else if(packet.payloadType===2127) {
      setTimeout(()=>this.rejectSubscribe
        ?respond(2142,{errorCode:'SUBSCRIPTION_REJECTED'})
        :respond(2128),25);
    } else if(packet.payloadType===2129) {
      queueMicrotask(()=>respond(2130));
    }
  }
  close() { if(this.readyState!==3){this.readyState=3;this.emit('close');} }
}

test('parallel requests await application auth, even after the WebSocket opens',async()=>{
  const sockets=[];
  const gateway=new CTraderGateway('test-client','test-secret',{
    socketFactory:()=>{
      const socket=new FakeBrokerSocket();sockets.push(socket);return socket;
    }
  });
  try {
    const channel=gateway.channels.demo;
    const first=channel.request(2149,{accessToken:'token-test-1'});
    // The socket is OPEN, but the broker has not acknowledged app auth yet.
    await new Promise(resolve=>setTimeout(resolve,10));
    const second=channel.request(2149,{accessToken:'token-test-2'});
    const results=await Promise.all([first,second]);
    assert.equal(results.length,2);
    assert.deepEqual(sockets[0].packets.slice(0,3),[2100,2149,2149]);
  } finally {sockets.forEach(s=>s.close());}
});

test('parallel symbol and quote requests share one in-flight account authorization',async()=>{
  const sockets=[];
  const gateway=new CTraderGateway('test-client','test-secret',{
    socketFactory:()=>{const socket=new FakeBrokerSocket();sockets.push(socket);return socket;}
  });
  try {
    const channel=gateway.channels.demo;
    await Promise.all([
      channel.account(12345,'read-only-test-token'),
      channel.account(12345,'read-only-test-token')
    ]);
    assert.equal(sockets[0].packets.filter(type=>type===2102).length,1);
  } finally {sockets.forEach(s=>s.close());}
});

test('parallel spot listeners both fail when cTrader rejects the initial subscription',async()=>{
  const sockets=[];
  const gateway=new CTraderGateway('test-client','test-secret',{
    socketFactory:()=>{
      const socket=new FakeBrokerSocket({rejectSubscribe:true});
      sockets.push(socket);return socket;
    }
  });
  try {
    const channel=gateway.channels.demo;
    const attempts=await Promise.allSettled([
      channel.subscribe(12345,'read-only-test-token',987,()=>{}),
      channel.subscribe(12345,'read-only-test-token',987,()=>{})
    ]);
    assert.deepEqual(attempts.map(a=>a.status),['rejected','rejected']);
    assert.equal(channel.listeners.size,0);
    assert.equal(sockets[0].packets.filter(type=>type===2127).length,1);
    // A subsequent attempt can recover without a ghost listener or old promise.
    sockets[0].rejectSubscribe=false;
    const stop=await channel.subscribe(12345,'read-only-test-token',987,()=>{});
    assert.equal(sockets[0].packets.filter(type=>type===2127).length,2);
    stop();
  } finally {sockets.forEach(s=>s.close());}
});

test('parallel spot listeners both wait for a single accepted subscription',async()=>{
  const sockets=[];
  const gateway=new CTraderGateway('test-client','test-secret',{
    socketFactory:()=>{const socket=new FakeBrokerSocket();sockets.push(socket);return socket;}
  });
  try {
    const channel=gateway.channels.demo;
    const pending=[
      channel.subscribe(12345,'read-only-test-token',987,()=>{}),
      channel.subscribe(12345,'read-only-test-token',987,()=>{})
    ];
    const unsubscribers=await Promise.all(pending);
    assert.equal(sockets[0].packets.filter(type=>type===2127).length,1);
    unsubscribers.forEach(stop=>stop());
    assert.equal(sockets[0].packets.filter(type=>type===2129).length,1);
  } finally {sockets.forEach(s=>s.close());}
});


test('an already logged-in account can load symbols and candles after token refresh',async()=>{
  const socket=new FakeBrokerSocket();
  const gateway=new CTraderGateway('test-client','test-secret',{socketFactory:()=>socket});
  try {
    const channel=gateway.channel(false);
    await channel.account(12345,'previous-test-token');
    socket.accountAuthError='ALREADY_LOGGED_IN';
    const symbols=await channel.symbols(12345,'refreshed-test-token');
    assert.deepEqual(symbols,[{symbolName:'XAUUSD',symbolId:987}]);
    const history=await channel.history(12345,'refreshed-test-token',987,3,0,18000000,1);
    assert.equal(history.candles[0].close,4000);
    assert.deepEqual(socket.packets,[2100,2102,2102,2114,2137]);
  } finally {socket.close();}
});

test('account authorization failures still block downstream reads',async()=>{
  const socket=new FakeBrokerSocket({accountAuthError:'ACCOUNT_NOT_AUTHORIZED'});
  const gateway=new CTraderGateway('test-client','test-secret',{socketFactory:()=>socket});
  try {
    await assert.rejects(gateway.channel(false).symbols(12345,'unauthorized-test-token'),
      {brokerCode:'ACCOUNT_NOT_AUTHORIZED'});
    assert.deepEqual(socket.packets,[2100,2102]);
  } finally {socket.close();}
});

test('a symbol-list response cannot be relabeled as another cTrader account',async()=>{
  const socket=new FakeBrokerSocket();
  const gateway=new CTraderGateway('test-client','test-secret',{socketFactory:()=>socket});
  try {
    const channel=gateway.channel(false);
    socket.symbolAccountOverride=54321;
    await assert.rejects(channel.symbols(12345,'read-only-test-token'), /symbol_account_mismatch/);
    socket.symbolAccountOverride=12345;
    socket.symbolPayloadOverride={symbolName:'XAUUSD',symbolId:987};
    await assert.rejects(channel.symbols(12345,'read-only-test-token'), /invalid_symbol_list/);
    socket.symbolPayloadOverride=[];
    assert.deepEqual(await channel.symbols(12345,'read-only-test-token'),[]);
  } finally {socket.close();}
});

test('a close-only handshake rejects and a later read reconnects', {timeout:1000}, async()=>{
  const sockets=[];
  const gateway=new CTraderGateway('unused','unused',{socketFactory:()=>{
    if(sockets.length===0){
      const closed=new EventEmitter();
      closed.readyState=0;
      queueMicrotask(()=>{closed.readyState=3;closed.emit('close');});
      sockets.push(closed);
      return closed;
    }
    const open=new FakeBrokerSocket();
    sockets.push(open);
    return open;
  }});
  const channel=gateway.channel(false);
  // Bound this witness independently of the transport's timeout so the old
  // behavior fails with an assertion rather than leaving a pending test.
  let timer;
  try {
    await assert.rejects(Promise.race([
      channel.request(2149,{accessToken:'synthetic'}),
      new Promise((_,reject)=>{timer=setTimeout(()=>reject(Error('still_pending')),150);})
    ]), /ctrader_socket_connection_failed/);
    const result=await channel.request(2149,{accessToken:'synthetic'});
    assert.deepEqual(result.ctidTraderAccount,[]);
    assert.deepEqual(sockets[1].packets,[2100,2149]);
  } finally {
    clearTimeout(timer);
    sockets[1]?.close();
  }
});

test('retired socket cannot dispatch a queued quote to a new subscription', async()=>{
  const sockets=[];
  const gateway=new CTraderGateway('unused','unused',{socketFactory:()=>{
    const socket=new FakeBrokerSocket();
    sockets.push(socket);
    return socket;
  }});
  const channel=gateway.channel(false);
  const received=[];
  const emit=(socket,bid)=>socket.emit('message',Buffer.from(JSON.stringify({
    payloadType:2131,payload:{ctidTraderAccountId:12345,symbolId:987,bid}
  })));
  try {
    const stopPrevious=await channel.subscribe(12345,'old-test-token',987,()=>{});
    sockets[0].close();
    const stopCurrent=await channel.subscribe(12345,'new-test-token',987,p=>received.push(p.bid));
    stopPrevious();
    emit(sockets[0],890);
    emit(sockets[1],990);
    assert.deepEqual(received,[990]);
    stopCurrent();
  } finally {sockets.forEach(s=>s.close());}
});

test('history queued on an old authenticated socket never moves to another socket', async()=>{
  const sockets=[];
  const gateway=new CTraderGateway('unused','unused',{socketFactory:()=>{
    const socket=new FakeBrokerSocket();
    sockets.push(socket);
    return socket;
  }});
  const channel=gateway.channel(false);
  const payload={ctidTraderAccountId:12345,symbolId:987,period:3,fromTimestamp:0,toTimestamp:18000000,count:1};
  let release;
  try {
    await channel.account(12345,'old-test-token');
    channel.historyQueue=new Promise(resolve=>{release=resolve;});
    const old=channel.queueHistory(2137,payload);
    // Attach the outcome observer immediately; release the queue only when
    // the replacement transport is already open and has app authentication.
    const outcome=old.then(()=> 'success',error=>error.message);
    sockets[0].close();
    await channel.account(12345,'new-test-token');
    release();
    assert.equal(await outcome,'cTrader connection closed');
    assert.equal(sockets[1].packets.includes(2137),false);
    const fresh=await channel.queueHistory(2137,payload);
    assert.equal(fresh.ctidTraderAccountId,12345);
    assert.equal(sockets[1].packets.filter(type=>type===2137).length,1);
  } finally {release?.();sockets.forEach(s=>s.close());}
});

test('cancelled owner history does not send a queued broker request or consume the next slot',async()=>{
  const socket=new FakeBrokerSocket();
  const channel=new CTraderGateway('unused','unused',{socketFactory:()=>socket}).channel(false);
  const stop=new AbortController();
  let release;
  try{
    await channel.account(12345,'test-read-only');
    channel.historyQueue=new Promise(resolve=>{release=resolve;});
    const req=channel.history(12345,'test-read-only',987,3,0,18000000,1,
      {older:true,signal:stop.signal});
    const observed=req.then(()=>null,e=>e.name);
    await new Promise(resolve=>setImmediate(resolve));
    stop.abort();
    release();
    assert.equal(await observed,'AbortError');
    assert.equal(socket.packets.filter(type=>type===2137).length,0);
    assert.equal(channel.nextHistoryAt,0);
    const fresh=await channel.history(12345,'test-read-only',987,3,0,18000000,1,{older:true});
    assert.equal(fresh.queryMode,'count_back');
    assert.equal(socket.packets.filter(type=>type===2137).length,1);
  }finally{release?.();socket.close();}
});
