import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {CTraderGateway,mergeReadOnlyAccountLists} from '../ctrader.mjs';
import {authPage} from '../auth-page.mjs';

const api=readFileSync(new URL('../api/index.mjs',import.meta.url),'utf8');
test('OAuth requests only accounts, and callback checks broker grant before handoff',()=>{
  assert.match(api,/redirect_uri:callback,scope:'accounts',product:'web'/);
  assert.doesNotMatch(api,/scope\s*:\s*['"]trading['"]/);
  const callback=api.slice(api.indexOf("path==='/auth/ctrader/callback'"),api.indexOf("path==='/auth/ctrader/redeem'"));
  assert.ok(callback.includes('await upstream.accounts(tokens.access)'));
  assert.ok(callback.indexOf('await upstream.accounts(tokens.access)')<callback.indexOf('const ticket=codec.seal'));
  for(const permissionScope of [1,'1','SCOPE_TRADE']) {
    assert.throws(()=>mergeReadOnlyAccountLists([{permissionScope,ctidTraderAccount:[]}]),/ctrader_view_only_required/);
  }
  assert.match(authPage('dummy','flutter').body,/accounts/);
});
test('HTTP route inventory contains no order route; transport blocks all non-allowlisted payloads',async()=>{
  const paths=[...api.matchAll(/path\s*===\s*'([^']+)'/g)].map(x=>x[1]).sort();
  assert.deepEqual(paths,[
    '/auth/ctrader/callback','/auth/ctrader/redeem','/auth/ctrader/start','/healthz',
    '/v1/accounts','/v1/candles','/v1/logout','/v1/session','/v1/spot','/v1/symbol-detail','/v1/symbols','/v1/ticks'
  ].sort());
  assert.match(api,/path!=='\/v1\/stream'/);
  assert.match(api,/payload.type!=='subscribe'/);
  const transport=readFileSync(new URL('../ctrader.mjs',import.meta.url),'utf8');
  assert.match(transport,/const REQUEST_RESPONSE = new Map\(\[\[2100,2101\],\[2149,2150\],\[2102,2103\],\[2114,2115\],\[2116,2117\],\[2137,2138\],\[2145,2146\],\[2127,2128\],\[2129,2130\]\]\)/);
  let networkCalls=0;
  const gateway=new CTraderGateway('test','test',{socketFactory:()=>{networkCalls++;throw Error('unexpected network');}});
  for(const mode of [true,false]){
    for(const operation of [2106,2108,2110,2111,2112,2113,2124,9999]){
      await assert.rejects(gateway.channel(mode).send(operation,{}),/Write or unsupported cTrader operation blocked/);
    }
  }
  assert.equal(networkCalls,0);
});
