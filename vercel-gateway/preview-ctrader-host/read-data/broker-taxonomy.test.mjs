import assert from 'node:assert/strict';
import {EventEmitter} from 'node:events';
import test from 'node:test';
import {CTraderGateway} from '../../ctrader.mjs';
import {createOwnerDataSymbols} from './owner-data-http.mjs';
import {createDemoMarketReader} from './read-market.mjs';

class Broker extends EventEmitter{
  seen=[];
  constructor(){
    super();this.readyState=0;
    queueMicrotask(()=>{this.readyState=1;this.emit('open');});
  }
  send(encoded,done){
    const req=JSON.parse(encoded);
    this.seen.push(req.payloadType);done();
    const account=Number(req.payload?.ctidTraderAccountId);
    const response={
      2100:[2101,{}],2102:[2103,{ctidTraderAccountId:account}],
      2114:[2115,{ctidTraderAccountId:account,symbol:[
        {symbolId:1,symbolName:'U001.demo',symbolCategoryId:'5'},
        {symbolId:2,symbolName:'XAUUSD.mock',symbolCategoryId:9},
        {symbolId:3,symbolName:'OIL.mock',symbolCategoryId:10},
        {symbolId:4,symbolName:'FX.mock',symbolCategoryId:11},
        {symbolId:5,symbolName:'CRYPTO.mock'},
      ]}],
      2160:[2161,{ctidTraderAccountId:this.wrongCategoryAccount?888:account,symbolCategory:[
        {id:5,assetClassId:'100',name:'Energies'},
        {id:9,assetClassId:100,name:'Metals'},
        {id:'9',assetClassId:100,name:'Duplicate category'},
        {id:10,assetClassId:100,name:'Invalid\u202E label'},
        {id:11,assetClassId:110,name:'Majors'},
      ]}],
      2153:[2154,{ctidTraderAccountId:this.wrongClassAccount?888:account,assetClass:[
        {id:100,name:'Commodities'},{id:110,name:'FX'},
      ]}],
    }[req.payloadType];
    assert.ok(response,'unexpected Open API request');
    queueMicrotask(()=>this.emit('message',Buffer.from(JSON.stringify({clientMsgId:req.clientMsgId,
      payloadType:response[0],payload:response[1]}))));
  }
  close(){if(this.readyState!==3){this.readyState=3;this.emit('close');}}
}

test('exact account-only catalog metadata uses the read-only protocol and never guesses from symbol codes',async()=>{
  const socket=new Broker();
  const channel=new CTraderGateway('fixture','fixture',{socketFactory:url=>{
    assert.ok(url.startsWith('wss://demo.'));return socket;
  }}).channel(false);
  try{
    const market=createDemoMarketReader({demoChannel:channel,vault:{
      use:(session,fn)=>{assert.equal(session,'lease-fixture');return fn({access:'fixture',accountId:'42'});},
    }});
    const request=(suffix='')=>new Request('https://tradelab-ctrader-preview-ro.vercel.app/v1/owner-read/symbols'+suffix,
      {headers:{authorization:'Bearer '+['T','A','X'].map(c=>c.repeat(20)).join('.')}});
    const served=createOwnerDataSymbols({enabled:true,
      readSymbols:(_token,signal,taxonomy)=>market.symbols('lease-fixture',{taxonomy,signal})});
    const flat=await (await served(request())).json();
    assert.deepEqual(socket.seen,[2100,2102,2114]);
    assert.deepEqual(flat.symbols.map(row=>Object.keys(row)),Array(5).fill(['id','name']));
    const enriched=await (await served(request('?taxonomy=1'))).json();
    assert.deepEqual(enriched.symbols,[
      {id:1,name:'U001.demo',category:'Energies',assetClass:'Commodities'},
      {id:2,name:'XAUUSD.mock'}, {id:3,name:'OIL.mock'},
      {id:4,name:'FX.mock',category:'Majors',assetClass:'FX'}, {id:5,name:'CRYPTO.mock'},
    ]);
    assert.deepEqual(socket.seen,[2100,2102,2114,2114,2160,2153]);
    assert.equal((await served(request('?taxonomy=1&account=42'))).status,404);
    assert.equal((await served(request('?taxonomy=1&taxonomy=1'))).status,404);
    socket.wrongClassAccount=true;
    const categoryOnly=await (await served(request('?taxonomy=1'))).json();
    assert.deepEqual(categoryOnly.symbols[0],{id:1,name:'U001.demo',category:'Energies'});
    socket.wrongCategoryAccount=true;
    assert.deepEqual(await (await served(request('?taxonomy=1'))).json(),flat);
  }finally{socket.close();}
});

test('optional taxonomy latency never prevents a proven flat catalog',async()=>{
  const never=()=>new Promise(()=>{});
  const market=createDemoMarketReader({vault:{use:(_lease,fn)=>fn({accountId:'9',access:'fixture'})},
    demoChannel:{symbols:async()=>[{symbolId:7,symbolName:'FX.fixture',symbolCategoryId:9}],
      symbolCategories:never,assetClasses:never}});
  assert.deepEqual(await market.symbols('lease-fixture',{taxonomy:true}),[{id:7,name:'FX.fixture'}]);
  const abort=new AbortController();
  const inFlight=market.symbols('lease-fixture',{taxonomy:true,signal:abort.signal});
  abort.abort();
  await assert.rejects(inFlight,{name:'AbortError'});
});

test('an optional stalled asset class does not erase account-verified categories',async()=>{
  let resolveClass,symbolCalls=0;
  const market=createDemoMarketReader({vault:{use:(_lease,fn)=>fn({accountId:'9',access:'fixture'})},
    demoChannel:{
      symbols:async()=>{symbolCalls++;return [{symbolId:7,symbolName:'FX.fixture',symbolCategoryId:9}];},
      symbolCategories:async()=>[{id:9,name:'Verified',assetClassId:21}],
      assetClasses:()=>new Promise(resolve=>{resolveClass=resolve;}),
    }});
  const rows=await market.symbols('lease-fixture',{taxonomy:true});
  assert.deepEqual(rows,[{id:7,name:'FX.fixture',category:'Verified'}]);
  resolveClass([{id:21,name:'Too late'}]);
  await Promise.resolve();
  assert.deepEqual(rows,[{id:7,name:'FX.fixture',category:'Verified'}]);
  const stopped=new AbortController();
  stopped.abort();
  await assert.rejects(market.symbols('lease-fixture',{taxonomy:true,signal:stopped.signal}),
    {name:'AbortError'});
  assert.equal(symbolCalls,1);
});
