import {test} from 'node:test';
import assert from 'node:assert/strict';
import {readEp40Json} from './ep40-body.mjs';

function request(chunks,length,{stall=false,cancel}={}){
  return new Request('https://fixture.invalid/',{method:'POST',duplex:'half',
    headers:length==null?{}:{'content-length':String(length)},
    body:new ReadableStream({start(controller){
      for(const chunk of chunks)controller.enqueue(chunk);
      if(!stall)controller.close();
    },cancel})});
}

test('strict UTF-8 decoding spans chunks and counts bytes with and without a declared length',async()=>{
  const raw=Buffer.from('{"value":"ب"}');
  const parts=Array.from(raw,b=>Uint8Array.of(b));
  const signal=new AbortController().signal;
  for(const length of [null,raw.length]){
    assert.deepEqual(await readEp40Json(request(parts,length),signal,raw.length),{value:'ب'});
  }
  for(const length of [0,raw.length-1,raw.length+1,'+14','1e1'])
    await assert.rejects(readEp40Json(request(parts,length),signal,64));
  await assert.rejects(readEp40Json(request(parts),signal,raw.length-1));
  await assert.rejects(readEp40Json(request([Uint8Array.of(34,255,34)]),signal,10));
});

test('cancellation interrupts a stalled incomplete read and never accepts a prefix', {timeout:1000},async()=>{
  const controller=new AbortController();
  let cancelled=0;
  const req=request([Buffer.from('{}')],null,{stall:true,cancel:()=>{cancelled++;}});
  const result=readEp40Json(req,controller.signal,16500);
  await new Promise(resolve=>setImmediate(resolve));
  controller.abort();
  await assert.rejects(result,{name:'AbortError'});
  assert.equal(cancelled,1);
  assert.equal(req.body.locked,false);
});
