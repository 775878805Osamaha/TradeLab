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
    'ticketRequest','historyRequest'].map(x=>[x,expectHandled]));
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
