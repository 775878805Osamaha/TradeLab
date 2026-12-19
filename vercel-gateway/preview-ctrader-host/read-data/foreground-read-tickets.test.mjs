import test from 'node:test';
import assert from 'node:assert/strict';
import {createForegroundTicketPorts,createRedisForegroundTicketStore} from './foreground-read-tickets.mjs';

test('separate stateless invocations recheck owner and DEMO expiry and never expose the OAuth lease',async()=>{
  let stamp=100000,revoked=false,record=null,key=null;
  const now=()=>stamp;
  const store=createRedisForegroundTicketStore({origin:'https://offline-test.upstash.io',
    token:'offline-server-redis-test',now,fetcher:async (_url,req)=>{
      const [op,k,v,px,ttl,nx]=JSON.parse(req.body);
      if(op==='SET'){assert.equal(px,'PX');assert.equal(nx,'NX');assert.ok(Number(ttl)<=45000);
        key=k;record=v;return {ok:true,json:async()=>({result:'OK'})};}
      return {ok:true,json:async()=>({result:k===key?record:null})};
    }});
  const binding={owner:'owner-a',lease:'L'.repeat(43),account:7,symbol:42,
    scope:'SCOPE_VIEW',demo:true,expires:170000};
  const opts={store,now,verifyOwner:async ({ownerSession})=>ownerSession==='valid-owner'?binding:null,
    verifyBinding:async r=>!revoked&&r.owner==='owner-a'&&r.account===7&&r.symbol===42};
  const first=createForegroundTicketPorts(opts),next=createForegroundTicketPorts(opts);
  await assert.rejects(first.issue({ownerSession:'wrong-owner',account:7,symbol:42}),/owner_required/);
  await assert.rejects(first.issue({ownerSession:'valid-owner',account:8,symbol:42}),/owner_required/);
  await assert.rejects(first.issue({ownerSession:'valid-owner',account:7,symbol:43}),/owner_required/);
  const val=await first.issue({ownerSession:'valid-owner',account:7,symbol:42});
  assert.deepEqual(Object.keys(val),['ticket','expiresUtcMs','symbol']);
  assert.equal(key.includes(val.ticket),false);
  assert.deepEqual(await next.authorize({ticket:val.ticket,symbol:42}),{lease:binding.lease});
  assert.equal(await next.authorize({ticket:val.ticket,symbol:43}),null);
  assert.equal(await next.authorize({ticket:(val.ticket[0]==='A'?'B':'A')+val.ticket.slice(1),symbol:42}),null);
  revoked=true;
  assert.equal(await next.authorize({ticket:val.ticket,symbol:42}),null);
  revoked=false;stamp=val.expiresUtcMs;
  assert.equal(await next.authorize({ticket:val.ticket,symbol:42}),null);
});

test('live and non-view provider claims cannot issue a ticket',async()=>{
  for(const [scope,demo] of [['SCOPE_TRADE',true],['SCOPE_VIEW',false]]){
    const ports=createForegroundTicketPorts({store:{read:async()=>null,putOnce:async()=>assert.fail()},
      verifyBinding:async()=>true,verifyOwner:async()=>({owner:'owner-a',lease:'L'.repeat(43),
        account:7,symbol:42,scope,demo,expires:Date.now()+60000})});
    await assert.rejects(ports.issue({ownerSession:'signed-owner',account:7,symbol:42}),/owner_required/);
  }
});

test('foreground ticket Redis transport shares cancellation and rejects error envelopes',async()=>{
  const origin='https://offline-test.upstash.io';
  const binding={owner:'owner-a',lease:'L'.repeat(43),account:7,symbol:42,
    scope:'SCOPE_VIEW',demo:true,expires:150000};
  let watch=0,mode='get_abort';
  let cancel=new AbortController();
  const store=createRedisForegroundTicketStore({origin,token:'offline-server-redis-test',
    now:()=>100000,fetcher:async (url,req)=>{
      assert.equal(url,origin);
      if(mode==='get_abort'){
        cancel.abort();
        assert.equal(req.signal.aborted,true);
        return Response.json({result:JSON.stringify(binding)});
      }
      if(mode==='set_abort'){
        cancel.abort();
        assert.equal(req.signal.aborted,true);
        return Response.json({result:'OK'});
      }
      return Response.json({result:'OK',error:'fixture storage error'});
    }});
  const ports=createForegroundTicketPorts({store,now:()=>100000,
    verifyOwner:async()=>binding,verifyBinding:async()=>{watch++;return true;}});
  await assert.rejects(ports.authorize({ticket:'A'.repeat(43),symbol:42,signal:cancel.signal}),
    {name:'AbortError'});
  assert.equal(watch,0);
  mode='set_abort';
  cancel=new AbortController();
  await assert.rejects(ports.issue({ownerSession:'verified',account:7,symbol:42,signal:cancel.signal}),
    {name:'AbortError'});
  mode='envelope_error';
  await assert.rejects(ports.issue({ownerSession:'verified',account:7,symbol:42}),
    /ticket_store_unavailable/);
});

test('ticket expiring during storage is not returned to its caller',async()=>{
  let stamp=100000;
  const ports=createForegroundTicketPorts({now:()=>stamp,
    store:{read:async()=>null,putOnce:async()=>{stamp=102000;return true;}},
    verifyBinding:async()=>true,verifyOwner:async()=>({owner:'owner-a',lease:'L'.repeat(43),
      account:7,symbol:42,scope:'SCOPE_VIEW',demo:true,expires:101000})});
  await assert.rejects(ports.issue({ownerSession:'verified',account:7,symbol:42}),/ticket_expired/);
});
