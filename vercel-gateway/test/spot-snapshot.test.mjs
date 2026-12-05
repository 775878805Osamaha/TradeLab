import test from 'node:test';
import assert from 'node:assert/strict';
import {getSpot} from '../spot-snapshot.mjs';

const event={bid:440000000,ask:440010000,timestamp:1795979000000};
const turn=()=>new Promise(resolve=>setImmediate(resolve));

test('spot event before broker acknowledgement waits and releases exactly once',async()=>{
  let acknowledge, released=0, settled=false;
  const channel={subscribe(id,access,symbol,cb){
    assert.equal(id,123);assert.equal(symbol,42);
    cb(event);
    return new Promise(resolve=>{acknowledge=()=>resolve(()=>released++);});
  }};
  const result=getSpot(channel,123,'test',42);
  result.then(()=>{settled=true;});
  await turn();
  assert.equal(settled,false);
  acknowledge();
  assert.deepEqual(await result,event);
  assert.equal(released,1);
});

test('timeout before acknowledgement releases eventual subscription',async()=>{
  let acknowledge,released=0;
  const channel={subscribe(){return new Promise(resolve=>{acknowledge=()=>resolve(()=>released++);});}};
  await assert.rejects(getSpot(channel,123,'test',42,{timeoutMs:10}),/quote_timeout/);
  acknowledge();
  await turn();
  assert.equal(released,1);
});

test('broker rejection after early event never publishes an unauthorized quote',async()=>{
  const channel={async subscribe(id,access,symbol,cb){cb(event);throw Error('ctrader_read_request_rejected');}};
  await assert.rejects(getSpot(channel,123,'test',42),/ctrader_read_request_rejected/);
});

test('missing broker timestamp and one-sided data cannot publish a quote',async()=>{
  let released=0;
  for(const partial of [{bid:1,ask:2},{bid:1,timestamp:event.timestamp}]){
    const channel={async subscribe(id,access,symbol,cb){cb(partial);return ()=>released++;}};
    await assert.rejects(getSpot(channel,123,'test',42,{timeoutMs:10}),/quote_timeout/);
  }
  assert.equal(released,2);
});

test('acknowledged split bid ask events preserve original broker prices and timestamp',async()=>{
  let emit,released=0;
  const channel={async subscribe(id,access,symbol,cb){emit=cb;return ()=>released++;}};
  const result=getSpot(channel,123,'test',42);
  await turn();
  emit({bid:event.bid,timestamp:event.timestamp});
  emit({ask:event.ask,timestamp:event.timestamp});
  assert.deepEqual(await result,event);
  assert.equal(released,1);
});
