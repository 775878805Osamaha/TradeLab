import {test,before,after} from 'node:test';
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {mkdtempSync,readFileSync,rmSync,writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {X509Certificate} from 'node:crypto';
import {privatePathValidator,statusDeadline} from './ep40-trust.mjs';

let dir,root,leaf,alt,stamp;
before(()=>{
  dir=mkdtempSync(join(tmpdir(),'tl-ep40-test-'));
  const ssl=(...args)=>execFileSync('/usr/bin/openssl',args,{cwd:dir,stdio:'pipe'});
  const read=name=>new X509Certificate(readFileSync(join(dir,name+'.crt'))).raw;
  for(const ca of ['test','other']){
    ssl('req','-x509','-newkey','ec','-pkeyopt','ec_paramgen_curve:P-256','-nodes','-days','1',
      '-keyout',ca+'.key','-out',ca+'.crt','-subj','/CN='+ca,'-set_serial','0x1000',
      '-addext','basicConstraints=critical,CA:TRUE','-addext','keyUsage=critical,keyCertSign,cRLSign');
  }
  ssl('req','-new','-newkey','ec','-pkeyopt','ec_paramgen_curve:P-256','-nodes',
    '-keyout','leaf.key','-out','leaf.csr','-subj','/CN=offline');
  writeFileSync(join(dir,'ext'),'basicConstraints=critical,CA:FALSE\nkeyUsage=critical,digitalSignature\nsubjectKeyIdentifier=hash\nauthorityKeyIdentifier=keyid\n');
  ssl('x509','-req','-in','leaf.csr','-CA','test.crt','-CAkey','test.key','-set_serial','0x1234',
    '-days','1','-out','leaf.crt','-extfile','ext');
  root=read('test');alt=read('other');leaf=read('leaf');
  stamp=Date.now();
});
after(()=>{if(dir)rmSync(dir,{recursive:true,force:true});});
function policy(entries={},now=()=>stamp){
  return privatePathValidator({roots:[root],status:{entries},received:stamp,expires:stamp+5000,now});
}

test('private PKIX accepts the fixture only under its reviewed authority',async()=>{
  const validate=policy();
  assert.deepEqual(await validate([leaf,root],stamp),{
    trusted:true,revocationChecked:2,revoked:false,validUntil:stamp+5000});
  for(const bad of [[leaf,alt],[root,leaf],[leaf,root,root],[leaf,alt,root],[leaf],
      [Buffer.concat([leaf,Buffer.from([0])]),root]]){
    await assert.rejects(validate(bad,stamp),/attestation_unavailable/);
  }
});
test('a suspension, revocation or stale snapshot closes the whole path',async()=>{
  for(const status of ['SUSPENDED','REVOKED']){
    for(const id of ['1234','1000','00001234']){
      const entries={[id]:{status}};
      const verify=policy(entries);
      delete entries[id];
      await assert.rejects(verify([leaf,root],stamp));
    }
  }
  for(const invalid of [{'1234':{status:'UNKNOWN'}},{'not-hex':{status:'REVOKED'}}])
    assert.throws(()=>policy(invalid));
  await assert.rejects(policy()([leaf,root],stamp-1));
  await assert.rejects(policy({},()=>stamp+5000)([leaf,root],stamp));
  let calls=0;
  await assert.rejects(policy({},()=>stamp+(calls++?5000:0))([leaf,root],stamp));
});
test('cache lifetime accounts for both origin date and age and cannot be prolonged',()=>{
  const received=Date.UTC(2025,0,1);
  const headers=(cc,age='4')=>new Headers({date:new Date(received-3000).toUTCString(),age,'cache-control':cc});
  assert.equal(statusDeadline(headers('public, max-age=60'),received),received+56000);
  assert.equal(statusDeadline(headers('max-age=60','1'),received),received+57000);
  for(const cc of ['max-age=4','no-store, max-age=60','max-age=60, max-age=60','private','max-age=-1']){
    assert.throws(()=>statusDeadline(headers(cc),received));
  }
});
