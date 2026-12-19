import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtempSync,rmSync,symlinkSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {spawnSync} from 'node:child_process';
import {randomBytes} from 'node:crypto';
import {openPrivateReadRuntime} from './persistent-runtime.mjs';
import {openHistoryJournal} from './history-journal.mjs';
import {checkRestartWitness} from './volume-qualification.mjs';

test('persisted witness crosses a process boundary and rejects the wrong drive witness and symlinks',()=>{
  const dir=mkdtempSync(join(tmpdir(),'tl-restart-'));
  try {
    const file=join(dir,'witness.db'),challenge=randomBytes(32).toString('base64url');
    assert.throws(()=>checkRestartWitness(file,'verify',challenge));
    checkRestartWitness(file,'write',challenge);
    const url=new URL('./volume-qualification.mjs',import.meta.url).href;
    const r=spawnSync(process.execPath,['--input-type=module','-e',
      `import {checkRestartWitness} from ${JSON.stringify(url)}; checkRestartWitness(process.argv[1],'verify',process.argv[2]);`,
      file,challenge],{encoding:'utf8'});
    assert.equal(r.status,0,r.stderr);
    assert.throws(()=>checkRestartWitness(file,'verify',randomBytes(32).toString('base64url')),/witness_mismatch/);
    symlinkSync(file,join(dir,'alias.db'));
    assert.throws(()=>checkRestartWitness(join(dir,'alias.db'),'verify',challenge),/unsafe_probe_file/);
  } finally {rmSync(dir,{recursive:true,force:true});}
});

test('private runtime consumes callback once, binds encrypted DEMO lease, persists fence and revokes',async()=>{
  const dir=mkdtempSync(join(tmpdir(),'tl-private-runtime-')), path=join(dir,'history.db');
  const cells=new Map(), claims=new Set();
  let exchanges=0;
  const owner={name:'fixture-owner'}, other={name:'another-owner'};
  const expires=Date.now()+120000;
  const callback={owner:owner.name,code:'offline-fixture-code',expires,accountId:7,scope:'accounts',
    redirectUri:'https://tradelab-ctrader-preview-ro.vercel.app/auth/ctrader/preview34/callback'};
  const options={
    openVolume:()=>openHistoryJournal(path,{requireLease:true}),
    bindingKey:randomBytes(32),
    authorizeOwner:async ctx=>ctx.name,
    authorizeCallback:async (_ctx,cb)=>cb,
    claimOnce:async (ns,digest)=>{
      assert.equal(ns,'tradelab.integratedpreview.ctrader.data_code');
      assert.match(digest,/^[A-Za-z0-9_-]{43}$/);
      if(claims.has(digest))return false;
      claims.add(digest);return true;
    },
    marketOptions:{
      vaultKey:randomBytes(32),clientId:'46509_fixture',clientSecret:'test-secret',
      store:{
        read:async k=>cells.get(k)??null,
        compareAndSet:async (k,old,value)=>{
          if((cells.get(k)??null)!==old)return false;
          cells.set(k,value);return true;
        },
      },
      demoOnlyGateway:{channel(live){
        assert.equal(live,false);
        return {
          request:async op=>{
            assert.equal(op,2149);
            return {permissionScope:'SCOPE_VIEW',ctidTraderAccount:[{isLive:false,ctidTraderAccountId:7}]};
          },
          symbols:async account=>{
            assert.equal(account,7);
            return [{symbolId:42,symbolName:'OFFLINE_XAU'}];
          },
        };
      }},
      fetcher:async url=>{
        assert.equal(url.hostname,'openapi.ctrader.com');
        exchanges++;
        return {ok:true,json:async()=>({accessToken:'fixture_access_token',refreshToken:'fixture_refresh_token',expiresIn:3600})};
      },
    },
  };
  let runtime=openPrivateReadRuntime(options);
  try {
    await assert.rejects(runtime.admitOwner(other,callback),/callback_rejected/);
    await assert.rejects(runtime.admitOwner(owner,{...callback,scope:'trading'}),/callback_rejected/);
    const binding=await runtime.admitOwner(owner,callback);
    await assert.rejects(runtime.admitOwner(owner,callback),/code_already_claimed/);
    assert.equal(exchanges,1);
    assert.equal(JSON.stringify([...cells.values()]).includes('fixture_access_token'),false);
    runtime.close();
    runtime=openPrivateReadRuntime(options);
    await assert.rejects(runtime.symbols(other,binding),/owner_session_mismatch/);
    assert.deepEqual(await runtime.symbols(owner,binding),[{id:42,name:'OFFLINE_XAU'}]);
    assert.equal(await runtime.revoke(owner,binding),true);
    await assert.rejects(runtime.symbols(owner,binding),/history_lease_revoked/);
  } finally {runtime.close();rmSync(dir,{recursive:true,force:true});}
});
