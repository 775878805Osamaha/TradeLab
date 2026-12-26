import test from 'node:test';
import assert from 'node:assert/strict';
import {spawnSync} from 'node:child_process';
import {mkdtempSync,rmSync,appendFileSync,existsSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {fileURLToPath} from 'node:url';

test('local tool emits unprivileged receipts only for verified artifact operations',t=>{
  const root=mkdtempSync(join(tmpdir(),'tl-private-tool-'));
  t.after(()=>rmSync(root,{recursive:true,force:true}));
  const script=fileURLToPath(new URL('./private-owner-artifact.mjs',import.meta.url));
  const run=(...args)=>spawnSync(process.execPath,[script,...args],{env:{},encoding:'utf8',timeout:8000});
  const out=join(root,'operator');
  function receipt(operation){
    const result=run(operation,out);
    assert.equal(result.status,0,result.stderr);
    assert.deepEqual(JSON.parse(result.stdout),{
      artifact:'tradelab.private-owner-tooling.v1',integrity:'verified',
      operation,enrollmentPerformed:false,deployable:false,
    });
  }
  receipt('build');
  receipt('verify');
  const mount=join(root,'owner.func');
  for(const failed of [run('enroll',out),run('build',out),run('build',mount)]){
    assert.equal(failed.status,1);
    assert.equal(failed.stdout,'');
    assert.ok(!failed.stderr.includes(root));
  }
  assert.equal(existsSync(mount),false);
  appendFileSync(join(out,'scripts','owner-passkey-enroll.mjs'),' ');
  assert.equal(run('verify',out).status,1);
});
