// Vercel/Node server factory. No default enablement or production routes.
import {createServer} from 'node:http';
import {WebSocketServer,WebSocket} from 'ws';
import {checkedHistory} from './foreground-http.mjs';

const route='/v1/owner-read/quotes';
const origin='https://tradelab-ctrader-preview-ro.vercel.app';
const leasePattern=/^[A-Za-z0-9_-]{43}$/;
const bearerPattern=/^Bearer ([A-Za-z0-9_-]{43})$/;
const deny=socket=>socket.end('HTTP/1.1 404 Not Found\r\nConnection: close\r\nContent-Length: 0\r\n\r\n');
const timeout=(ms,signal)=>new Promise(resolve=>{
  const finish=()=>{clearTimeout(timer);signal.removeEventListener('abort',finish);resolve(null);};
  const timer=setTimeout(finish,ms);
  timer.unref();
  signal.addEventListener('abort',finish,{once:true});
  if(signal.aborted)finish();
});

export function createForegroundVercelServer({enabled=false,previewProbeHost=null,authorize,issueTicket,market,
  lifeMs=25000,checkMs=2500,expectedOrigin=origin}={}){
  if(typeof enabled!=='boolean'||(enabled&&(typeof authorize!=='function'||
      typeof market?.stream!=='function'||typeof market?.assertSessionActive!=='function'))||
      !Number.isInteger(lifeMs)||lifeMs<100||lifeMs>25000||
      !Number.isInteger(checkMs)||checkMs<50||checkMs>2500)throw Error('foreground_config');
  const expected=new URL(expectedOrigin);
  if(expected.protocol!=='https:'||expected.origin!==expectedOrigin)throw Error('foreground_origin_config');
  function requestParts(req){
    if(!enabled||req.method!=='GET'||req.headers.host!==expected.host||
       (req.headers.origin!==undefined&&req.headers.origin!==expectedOrigin))return null;
    try{
      const m=bearerPattern.exec(req.headers.authorization??'');
      const url=new URL(req.url??'/',expected);
      const symbol=Number(url.searchParams.get('symbol'));
      if(!m||url.origin!==expectedOrigin||url.hash||!Number.isSafeInteger(symbol)||
         symbol<1||String(symbol)!==url.searchParams.get('symbol'))return null;
      return {ticket:m[1],url,symbol};
    }catch{return null;}
  }
  async function admission(input,signal){
    return Promise.race([authorize({ticket:input.ticket,symbol:input.symbol,signal}),timeout(2500,signal)]);
  }
  const empty=res=>{res.writeHead(404,{'Cache-Control':'no-store'});res.end();};
  function ownerTicket(req,res){
    if(!enabled||typeof issueTicket!=='function'||req.method!=='POST'||
       req.url!=='/v1/owner-read/ticket'||req.headers.host!==expected.host||
       (req.headers.origin!==undefined&&req.headers.origin!==expectedOrigin)||
       !/^application\/json(?:; charset=utf-8)?$/i.test(req.headers['content-type']??'')||
       !/^[0-9]{1,3}$/.test(req.headers['content-length']??'')||
       Number(req.headers['content-length'])>128||occupied>=4){empty(res);return;}
    const m=/^Bearer ([A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+)$/.exec(req.headers.authorization??'');
    if(!m||m[1].length>6144){empty(res);return;}
    occupied++;
    const local=new AbortController();
    const signal=AbortSignal.any([local.signal,AbortSignal.timeout(5000)]);
    res.once('close',()=>{local.abort();occupied--;});
    void (async()=>{
      const chunks=[];let bytes=0;
      for await(const chunk of req){
        bytes+=chunk.length;
        if(bytes>128)throw Error('request_rejected');
        chunks.push(chunk);
      }
      const parsed=JSON.parse(Buffer.concat(chunks).toString('utf8'));
      const {account,symbol}=parsed;
      if(Object.keys(parsed).length!==2||!Number.isSafeInteger(account)||account<1||
         !Number.isSafeInteger(symbol)||symbol<1)throw Error('request_rejected');
      signal.throwIfAborted();
      const out=await Promise.race([issueTicket({ownerSession:m[1],account,symbol,signal}),timeout(4800,signal)]);
      signal.throwIfAborted();
      if(!out||typeof out.ticket!=='string'||!leasePattern.test(out.ticket)||
         !Number.isSafeInteger(out.expiresUtcMs)||out.expiresUtcMs<=Date.now()||
         out.expiresUtcMs>Date.now()+60000||out.symbol!==symbol)throw Error('owner_required');
      res.writeHead(200,{'Cache-Control':'no-store','Content-Type':'application/json'});
      res.end(JSON.stringify({ticket:out.ticket,expiresUtcMs:out.expiresUtcMs,symbol}));
    })().catch(()=>{if(!res.destroyed&&!res.headersSent)empty(res);});
  }
  const server=createServer({maxHeaderSize:8192,requestTimeout:10000},(req,res)=>{
    if(!enabled && previewProbeHost && req.headers.host===previewProbeHost &&
       req.method==='GET' && req.url===route && req.headers.authorization===undefined){
      res.writeHead(426,{'Cache-Control':'no-store','Upgrade':'websocket',
        'Content-Type':'application/json'});
      res.end(JSON.stringify({transport:'websocket',enabled:false,provider:'not_checked'}));
      return;
    }
    if(req.url==='/v1/owner-read/ticket'){ownerTicket(req,res);return;}
    const input=requestParts(req);
    if(!input||input.url.pathname!=='/v1/owner-read/history'||
       input.url.searchParams.size!==4||typeof market.historyPage!=='function'){empty(res);return;}
    const p=input.url.searchParams;
    const period=p.get('period'),from=Number(p.get('from')),to=Number(p.get('to'));
    if(!/^(M1|M2|M3|M4|M5|M10|M15|M30|H1|H4|H12|D1|W1|MN1)$/.test(period??'')||
       !Number.isSafeInteger(from)||!Number.isSafeInteger(to)||from<1||from>to||to>Date.now()||
       String(from)!==p.get('from')||String(to)!==p.get('to')){empty(res);return;}
    if(occupied>=4){empty(res);return;}
    occupied++;
    const local=new AbortController();
    const signal=AbortSignal.any([local.signal,AbortSignal.timeout(12000)]);
    res.once('close',()=>{local.abort();occupied--;});
    void (async()=>{
      const allowed=await admission(input,signal),lease=allowed?.lease;
      if(typeof lease!=='string'||!leasePattern.test(lease))throw Error('owner_required');
      signal.throwIfAborted();
      await market.assertSessionActive(lease);
      const page=await market.historyPage(lease,{symbol:input.symbol,period,from,to},signal);
      const current=await admission(input,signal);
      if(current?.lease!==lease)throw Error('owner_required');
      await market.assertSessionActive(lease);
      signal.throwIfAborted();
      const checked=checkedHistory(page,{period,from,to,now:Date.now()});
      res.writeHead(200,{'Cache-Control':'no-store','Content-Type':'application/json'});
      res.end(JSON.stringify(checked));
    })().catch(()=>{if(!res.destroyed&&!res.headersSent)empty(res);});
  });
  const wss=new WebSocketServer({noServer:true,maxPayload:128,perMessageDeflate:false});
  let occupied=0;
  server.on('upgrade',(req,socket,head)=>{
    const input=requestParts(req);
    if(!input||occupied>=4||input.url.pathname!==route||
       input.url.searchParams.size!==1){deny(socket);return;}
    const {symbol}=input;
    occupied++;
    const abort=new AbortController();
    socket.once('close',()=>{abort.abort();occupied--;});
    socket.once('error',()=>socket.destroy());
    void (async()=>{
      // authorize must resolve the server-side owner ticket/lease for this
      // symbol and enforce its existing nonce and revocation admission.
      const runCheck=()=>admission(input,abort.signal);
      const allowed=await runCheck();
      const lease=allowed?.lease;
      if(typeof lease!=='string'||!leasePattern.test(lease)||abort.signal.aborted){deny(socket);return;}
      const assertOwner=async()=>{
        abort.signal.throwIfAborted();
        const current=await runCheck();
        if(current?.lease!==lease)throw Error('owner_required');
        await market.assertSessionActive(lease);
        abort.signal.throwIfAborted();
      };
      await assertOwner();
      if(socket.destroyed)return;
      wss.handleUpgrade(req,socket,head,ws=>{
        const finish=(code,reason)=>{abort.abort();if(ws.readyState===WebSocket.OPEN)ws.close(code,reason);};
        const timer=setTimeout(()=>finish(1012,'reconnect'),lifeMs);
        const monitor=setInterval(()=>{
          if(checking||abort.signal.aborted)return;
          checking=true;
          assertOwner().catch(()=>finish(1008,'not_authorized')).finally(()=>{checking=false;});
        },checkMs);
        let checking=false;
        ws.once('close',()=>{clearTimeout(timer);clearInterval(monitor);abort.abort();});
        ws.once('error',()=>finish(1011,'stream_unavailable'));
        ws.on('message',()=>finish(1008,'read_only'));
        void market.stream(lease,{symbol,signal:abort.signal,assertOwner,deliver:async frame=>{
          await assertOwner();
          if(ws.readyState!==WebSocket.OPEN||ws.bufferedAmount>8192)throw Error('consumer_unavailable');
          const {timestamp,bid,ask,spread}=frame.quote??{};
          if(!Number.isSafeInteger(timestamp)||![bid,ask,spread].every(Number.isFinite)||
             bid<=0||ask<bid||spread<0)throw Error('invalid_quote');
          // Only normalized display fields. Never serialize the grant/session.
          const body=JSON.stringify({type:'quote',symbol,timestamp,bid,ask,spread,
            gapUnverified:frame.gapUnverified===true,previousPublishedUtcMs:
              Number.isSafeInteger(frame.previousPublishedUtcMs)?frame.previousPublishedUtcMs:null});
          await new Promise((resolve,reject)=>ws.send(body,error=>error?reject(error):resolve()));
        }}).then(()=>finish(1012,'reconnect'),()=>finish(1011,'stream_unavailable'));
      });
    })().catch(()=>{if(!socket.destroyed)deny(socket);});
  });
  return server;
}
