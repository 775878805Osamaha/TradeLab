import assert from 'node:assert/strict';
import test from 'node:test';
import staging from './readonly.mjs';

async function query(url) {
  const state = {};
  await staging({url, method:'GET', headers:{}},{
    writeHead(status,headers) { Object.assign(state,{status,headers}); },
    end(body) {state.json = JSON.parse(body);}
  });
  return state;
}

test('isolated public staging handles platform rewrites without enabling accounts', async () => {
  for(const url of [
    '/auth/ctrader/preview34/readiness',
    '/auth/ctrader/preview34/readiness?__tl=ready',
    '/api/readonly?__tl=ready',
  ]) {
    const res = await query(url);
    assert.equal(res.status,200);
    assert.deepEqual(res.json,{protocol:'tradelab.preview34.ctrader.v1',
      enabled:false,scope:'accounts',readOnly:true});
    assert.equal(res.headers['Cache-Control'],'no-store');
  }
  const paths = ['/v1/accounts','/v1/symbols','/v1/candles','/.well-known/assetlinks.json',
    '/auth/ctrader/preview34/start','/auth/ctrader/preview34/callback','/api/readonly?__tl=trade'];
  for(const path of paths) assert.equal((await query(path)).status,404);
  assert.equal((await query('/auth/ctrader/preview34/readiness?__tl=ready&__tl=ready')).status,400);
});
