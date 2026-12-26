import {readFileSync} from 'node:fs';
import {strict as assert} from 'node:assert';
import {test} from 'node:test';
import {createHandler} from './api/index.mjs';

const host='tradelab-ctrader-preview-candidate-775878805osamaha.vercel.app';
const env={VERCEL_ENV:'preview',VERCEL_URL:host};
function run(url,opts={}){
  const {effective=env,headers={host},method='GET'}=opts;
  const record={};
  createHandler(effective)({url,method,headers},{
    writeHead(status,headers){record.status=status;record.headers=headers;},
    end(body){record.body=body;},
  });
  return record;
}
const config=JSON.parse(readFileSync(new URL('./vercel.json',import.meta.url),'utf8'));
test('each exact Vercel mount agrees with the callable handler and safe headers',()=>{
  assert.equal(config.rewrites.length,7);
  for(const {source,destination} of config.rewrites){
    const r=run(source);
    assert.deepEqual(run(destination),r);
    assert.equal(r.status,/\/(?:options|verify|callback)$/.test(source)?404:200);
    assert.equal(r.headers.Location,undefined);
    assert.equal(r.headers['Set-Cookie'],undefined);
    assert.equal(r.headers['Cache-Control'],'no-store');
  }
});
test('no production, custom aliases, external host or user/OAuth input',()=>{
  const path='/auth/ctrader/preview34/owner-connect';
  for(const opts of [
    {effective:{...env,VERCEL_ENV:'production'}},
    {effective:{...env,VERCEL_ENV:undefined}},
    {effective:{...env,VERCEL_URL:'tradelab-ctrader-preview-ro.vercel.app'},
     headers:{host:'tradelab-ctrader-preview-ro.vercel.app'}},
    {headers:{host:'other.invalid'}},{method:'POST'},
  ])assert.equal(run(path,opts).status,404);
  assert.equal(run(path+'?code=test').status,404);
  assert.equal(run('/api/index?fixture_route=readiness&code=test').status,404);
});
test('readiness and App Links cannot activate a real owner session',()=>{
  const readiness=JSON.parse(run('/auth/ctrader/preview34/owner-connect/readiness').body);
  assert.deepEqual(readiness,{enabled:false,fixture:true,scope:'accounts',ownerOAuthQualified:false,
    authorizationOrigin:'https://id.ctrader.com',authorizationPath:'/my/settings/openapi/grantingaccess/'});
  assert.deepEqual(JSON.parse(run('/.well-known/assetlinks.json').body),[]);
  assert.equal(run('/auth/ctrader/preview34/callback?code=fake').status,404);
});
