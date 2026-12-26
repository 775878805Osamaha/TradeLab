import { createServer } from 'node:http';
import { randomUUID } from 'node:crypto';
import { WebSocketServer, WebSocket } from 'ws';

// Transport-only smoke test. No provider I/O, Redis, secrets or fake quotes.
const expected=process.env.VERCEL_URL;
const active=process.env.VERCEL_ENV==='preview'&&typeof expected==='string'&&
  /^[a-z0-9-]+\.vercel\.app$/.test(expected);
function allowed(req){return active&&req.method==='GET'&&req.headers.host===expected&&
  (req.headers.origin===undefined||req.headers.origin==='https://'+expected)&&
  req.url?.split('?',1)[0]==='/api/index';}
const server=createServer((req,res)=>{
  res.setHeader('Cache-Control','no-store');
  if(!allowed(req)){res.writeHead(404);res.end();return;}
  res.writeHead(200,{'Content-Type':'application/json'});
  res.end(JSON.stringify({probe:'tradelab-ws-transport-v1',marketData:false,oauthAttempted:false}));
});
const wss=new WebSocketServer({noServer:true,perMessageDeflate:false,maxPayload:128});
let activeSockets=0;
server.on('upgrade',(req,socket,head)=>{
  if(!allowed(req)||activeSockets>=2){socket.end('HTTP/1.1 404 Not Found\r\nConnection: close\r\nContent-Length: 0\r\n\r\n');return;}
  socket.on('error',()=>socket.destroy());
  wss.handleUpgrade(req,socket,head,ws=>{
    activeSockets++;
    const id=randomUUID();
    const timer=setTimeout(()=>{if(ws.readyState===WebSocket.OPEN)ws.close(1012,'reconnect');},750);
    ws.once('close',()=>{clearTimeout(timer);activeSockets--;});
    ws.on('error',()=>ws.terminate());
    ws.on('message',()=>ws.close(1008,'transport_probe_only'));
    ws.send(JSON.stringify({type:'transport_probe',connection:id,marketData:false}));
  });
});
export default server;
