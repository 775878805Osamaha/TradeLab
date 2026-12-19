import assert from 'node:assert/strict';
import {spawn,execFile} from 'node:child_process';
import {randomBytes} from 'node:crypto';
import {createServer} from 'node:net';
import {mkdtempSync,rmSync} from 'node:fs';
import {dirname,join} from 'node:path';
import {tmpdir} from 'node:os';
import {setTimeout as sleep} from 'node:timers/promises';
import {promisify} from 'node:util';
import test from 'node:test';
import {qualifyOwnerRedis} from './qualify-owner-redis.mjs';

const execute=promisify(execFile),redisServer=process.env.TRADELAB_REDIS_FIXTURE_BINARY;
const testEnv={VERCEL_ENV:'production',PREVIEW_CTRADER_RUN_OWNER_REDIS_QA:'true',
  KV_REST_API_URL:'https://fixture.upstash.io',KV_REST_API_TOKEN:'fixture-redis-bearer-not-a-secret'};
test('operator preflight is closed by default, before a credential or network lookup',async()=>{
  for(const env of [{},{...testEnv,VERCEL_ENV:'preview'},{...testEnv,PREVIEW_CTRADER_RUN_OWNER_REDIS_QA:'false'}])
    await assert.rejects(qualifyOwnerRedis(env,{fetcher:()=>assert.fail('unexpected network')}),
      /protected_redis_preflight_required/);
});
test('two instances run Redis Lua/TTL admission operations through an isolated real Redis fixture',
  {skip:!redisServer,timeout:15000},async()=>{
    // Local loopback only, with a per-run password and no persistence,
    // installed service or production credentials. Not an Upstash TLS test.
    const listen=createServer();
    await new Promise((resolve,reject)=>listen.once('error',reject).listen(0,'127.0.0.1',resolve));
    const port=String(listen.address().port);
    await new Promise(resolve=>listen.close(resolve));
    const password=randomBytes(24).toString('base64url');
    const dir=mkdtempSync(join(tmpdir(),'qa-r-'));
    const child=spawn(redisServer,['--port',port,'--bind','127.0.0.1','--protected-mode','yes',
      '--requirepass',password,'--save','','--appendonly','no','--dir',dir],{stdio:'ignore'});
    const completed=new Promise(resolve=>{child.once('close',resolve);child.once('error',resolve);});
    const bin=join(dirname(redisServer),'redis-cli');
    const cmd=async (...args)=>{
      const {stdout}=await execute(bin,['-h','127.0.0.1','-p',port,'--json',...args.map(String)],
        {timeout:2000,env:{REDISCLI_AUTH:password}});
      return JSON.parse(stdout);
    };
    try{
      for(let attempt=0;;attempt++){
        try{assert.equal(await cmd('PING'),'PONG');break;}
        catch(error){if(attempt===20)throw error;await sleep(50);}
      }
      let commands=0;
      const fetcher=async (url,{body,headers})=>{
        assert.equal(url,testEnv.KV_REST_API_URL);
        assert.equal(headers.Authorization,'Bearer '+testEnv.KV_REST_API_TOKEN);
        const args=JSON.parse(body);
        assert.ok(['GET','SET','EVAL'].includes(args[0]));
        commands++;
        return Response.json({result:await cmd(...args)});
      };
      assert.deepEqual(await qualifyOwnerRedis(testEnv,{fetcher}),{
        redis:'local-test-transport',independentWorkers:2,providerNetworkRequests:0,
        singleUseInvitation:true,singleUseCallback:true,singleUseHandoff:true,
        crossWorkerReadAndRevocation:true,
      });
      assert.ok(commands>10&&commands<80);
      // Only the used-code replay guard and unusable revoked vault record
      // can remain; both have finite, positive TTLs.
      const leftovers=await cmd('KEYS','*');
      assert.equal(leftovers.length,2);
      for(const key of leftovers)assert.ok((await cmd('PTTL',key))>0);
    }finally{
      child.kill();
      await completed;
      rmSync(dir,{recursive:true,force:true});
    }
  });
