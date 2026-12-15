import {test} from 'node:test';
import assert from 'node:assert/strict';
import {createForegroundHttp} from './foreground-http.mjs';
import {createOwnerDataRouter} from './owner-data-router.mjs';

const origin='https://tradelab-ctrader-preview-ro.vercel.app';
const history=origin+'/v1/owner-read/history';
const issue=origin+'/v1/owner-read/ticket';
const ticket='t'.repeat(43),lease='l'.repeat(43),now=1800000;
const args='?symbol=19&period=M1&from=600000&to=1200000';

test('HTTP tickets and closed history expose only authorized fields and no broker lease',async()=>{
  let admitted=0;
  const ports={
    issue({ownerSession,account,symbol}){
      assert.equal(ownerSession,'signed.app.session');assert.equal(account,42);assert.equal(symbol,19);
      return {symbol,ticket,expiresUtcMs:now+45000,lease};
    },
    authorize(input){admitted++;return input.symbol===19&&input.ticket===ticket?{lease}:null;},
  };
  const market={assertSessionActive(l){assert.equal(l,lease);},
    historyPage(l,p){
      assert.equal(l,lease);assert.deepEqual(p,{symbol:19,period:'M1',from:600000,to:1200000});
      return {candles:[{timestamp:1200000,open:2,high:3,low:1,close:2,volume:8,lease}],
        nextTo:1199999,status:'continue',uncertainGaps:[]};
    }};
  const handler=createForegroundHttp({market,ports,now:()=>now});
  const post=new Request(issue,{method:'POST',body:'{"account":42,"symbol":19}',
    headers:{authorization:'Bearer signed.app.session','content-type':'application/json'}});
  const r=await handler.ticketRequest(post);
  assert.equal(r.headers.get('cache-control'),'no-store');
  assert.deepEqual(await r.json(),{ticket,expiresUtcMs:now+45000,symbol:19});
  const page=await handler.historyRequest(new Request(history+args,{headers:{authorization:'Bearer '+ticket}}));
  assert.equal(page.status,200);
  assert.equal(admitted,2);
  assert.deepEqual(await page.json(),{candles:[{timestamp:1200000,open:2,high:3,low:1,close:2,volume:8}],
    nextTo:1199999,status:'continue',uncertainGaps:[]});
});

test('wrong origin, query override, stale lease and a page in flight during revocation fail closed',async()=>{
  let active=true,brokerCalls=0;
  const handler=createForegroundHttp({now:()=>now,ports:{issue(){assert.fail();},
    authorize(){return active?{lease}:null;}},market:{assertSessionActive(){},
    async historyPage(){brokerCalls++;active=false;return {candles:[],nextTo:null,
      uncertainGaps:[],status:'broker_empty_unverified'};}}});
  const req=(url,h={})=>new Request(url,{headers:{authorization:'Bearer '+ticket,...h}});
  for(const r of [req(history+args+'&symbol=999'),req(history+args,{origin:'https://other.invalid'}),
    req(history+args,{authorization:'Bearer app.signed.session'}),req(history+args,{cookie:'x=1'}),
    req(history+args.replace('from=600000','from=600000&from=600001'))])
    assert.equal((await handler.historyRequest(r)).status,404);
  assert.equal(brokerCalls,0);
  assert.equal((await handler.historyRequest(req(history+args))).status,404);
  assert.equal(brokerCalls,1);
  assert.equal((await handler.historyRequest(req(history+args))).status,404);
  assert.equal(brokerCalls,1);
});

test('owner function dispatch is disabled by default; no alias, operator or certificate route',async()=>{
  const expectHandled=req=>new Response(req.url,{status:200});
  const runtime=Object.fromEntries(['startRequest','callbackRequest','redeemRequest','symbolsRequest',
    'ticketRequest','historyRequest','sessionRequest','sessionRevokeRequest','snapshotRequest'].map(x=>[x,expectHandled]));
  assert.throws(()=>createOwnerDataRouter({runtime:{},enabled:true}),/configuration/);
  assert.equal((await createOwnerDataRouter({runtime})(new Request(history+args))).status,404);
  const active=createOwnerDataRouter({runtime,enabled:true});
  const accepted=await active(new Request(history+args));
  assert.equal(accepted.status,200);
  assert.equal(await accepted.text(),history+args);
  for(const url of [origin+'/api/readonly?__tl=callback',origin+'/.well-known/assetlinks.json',
    origin+'/v1/owner-read/issue-invite','https://wrong.example/v1/owner-read/history'])
    assert.equal((await active(new Request(url))).status,404);
  assert.equal((await active(new Request(issue))).status,404);
});

test('foreground history fails closed on contradictory ranges, exact cursors and gap witnesses',async()=>{
  const scope='?symbol=19&period=M1&from=600000&to=1800000';
  const req=new Request(history+scope,{headers:{authorization:'Bearer '+ticket}});
  const candle=(timestamp,extra={})=>({timestamp,open:2,high:3,low:1,close:2,volume:8,...extra});
  const first=candle(660000),last=candle(780000);
  const gap={after:660000,before:780000};
  const normal={candles:[first,last],nextTo:659999,status:'continue',uncertainGaps:[gap]};
  let page=normal;
  const handler=createForegroundHttp({now:()=>now,ports:{issue(){assert.fail();},
    authorize(){return {lease};}},market:{assertSessionActive(){},historyPage(){return page;}}});
  assert.equal((await handler.historyRequest(req)).status,200);
  for(const fields of [
    {nextTo:660000},{nextTo:599999},{candles:[]},{uncertainGaps:[]},
    {uncertainGaps:[{after:660000,before:840000}]},{uncertainGaps:[gap,gap]},
    {candles:[last,first]},{candles:[first,first]},{candles:[candle(660001),last]},
    {candles:[candle(540000),last]},{candles:[first,candle(1800000)]},
    {candles:[candle(660000,{high:1}),last]},
    {candles:[candle(660000,{volume:0.25}),last]},
    {candles:[candle(660000,{volume:-1}),last]},
    {status:'unexpected'},{status:'range_lower_edge_reached',nextTo:659999},
    {status:'broker_empty_unverified',nextTo:null},
  ]){
    page={...normal,...fields};
    const response=await handler.historyRequest(req);
    assert.equal(response.status,404,JSON.stringify(fields));
    assert.equal(response.body,null);
  }
  for(const status of ['range_lower_edge_reached','broker_empty_unverified','broker_empty_truncated',
    'range_has_no_closed_bars']){
    page={candles:[],uncertainGaps:[],nextTo:null,status};
    assert.equal((await handler.historyRequest(req)).status,200,status);
  }
  page={candles:[],uncertainGaps:[],nextTo:1800000,status:'calendar_confirmation_required'};
  assert.equal((await handler.historyRequest(req)).status,404);
  assert.equal((await handler.historyRequest(new Request(history+scope.replace('M1','W1'),
    {headers:{authorization:'Bearer '+ticket}}))).status,200);
});

test('serverless history requires the exact fixed-slot grid, not just whole minutes',async()=>{
  let timestamp=660000;
  const market={assertSessionActive(){},historyPage(){return {
    candles:[{timestamp,open:2,high:3,low:1,close:2,volume:8}],
    nextTo:null,status:'range_lower_edge_reached',uncertainGaps:[],
  };}};
  const handler=createForegroundHttp({market,ports:{authorize:()=>({lease}),issue(){}},now:()=>now});
  const req=new Request(history+args.replace('M1','M10'),{headers:{authorization:'Bearer '+ticket}});
  const rejected=await handler.historyRequest(req);
  assert.equal(rejected.status,404);
  assert.equal(rejected.body,null);
  timestamp=600000;
  const verified=await handler.historyRequest(req);
  assert.equal(verified.status,200);
  assert.equal((await verified.json()).candles[0].timestamp,timestamp);
});
