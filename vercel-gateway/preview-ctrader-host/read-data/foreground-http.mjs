// Bounded serverless reads. The WebSocket server and platform routing are
// independent; this adapter does not create a socket or enable a deployment.
import {ownerDataJsonHeader,readOwnerDataBody} from './owner-data-http.mjs';
import {periods} from './read-market.mjs';

const origin='https://tradelab-ctrader-preview-ro.vercel.app';
const ticketPath='/v1/owner-read/ticket',historyPath='/v1/owner-read/history';
const signed=/^Bearer ([A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+)$/;
const opaque=/^[A-Za-z0-9_-]{43}$/;
const pos=n=>Number.isSafeInteger(n)&&n>0;
const headers={'Cache-Control':'no-store','X-Content-Type-Options':'nosniff',
  'Referrer-Policy':'no-referrer'};
const reject=()=>new Response(null,{status:404,headers});
const accepts=req=>!req.headers.has('cookie')&&
  (!req.headers.has('origin')||req.headers.get('origin')===origin);

export function createForegroundHttp({ports,market,now=Date.now}){
  if(typeof ports?.authorize!=='function'||typeof ports?.issue!=='function'||
     typeof market?.assertSessionActive!=='function')throw Error('foreground_http_configuration');
  return {
    async ticketRequest(req){
      const auth=signed.exec(req.headers.get('authorization')??'')?.[1];
      if(req.url!==origin+ticketPath||req.method!=='POST'||!accepts(req)||
         !ownerDataJsonHeader.test(req.headers.get('content-type')??'')||
         !auth||auth.length>180)return reject();
      const signal=AbortSignal.any([req.signal,AbortSignal.timeout(6500)]);
      try{
        const body=await readOwnerDataBody(req,signal);
        if(!body||Object.keys(body).length!==2||!pos(body.account)||!pos(body.symbol))return reject();
        const {account,symbol}=body;
        const r=await ports.issue({ownerSession:auth,account,symbol,signal});
        signal.throwIfAborted();
        const left=r?.expiresUtcMs-now();
        if(r?.symbol!==symbol||typeof r.ticket!=='string'||!opaque.test(r.ticket)||
           !pos(left)||left>60000)return reject();
        return Response.json({ticket:r.ticket,expiresUtcMs:r.expiresUtcMs,symbol},{headers});
      }catch{return reject();}
    },
    async historyRequest(req){
      const url=new URL(req.url),p=url.searchParams;
      const credential=req.headers.get('authorization')??'';
      const ticket=credential.startsWith('Bearer ')?credential.slice(7):'';
      if(url.origin!==origin||url.pathname!==historyPath||url.username||url.password||
         url.hash||req.method!=='GET'||!accepts(req)||!opaque.test(ticket)||
         p.size!==4||typeof market.historyPage!=='function')return reject();
      const symbol=Number(p.get('symbol')),period=p.get('period');
      const from=Number(p.get('from')),to=Number(p.get('to'));
      if(!pos(symbol)||!Object.hasOwn(periods,period)||!pos(from)||!pos(to)||
         from>to||to>now()||String(symbol)!==p.get('symbol')||
         String(from)!==p.get('from')||String(to)!==p.get('to'))return reject();
      const signal=AbortSignal.any([req.signal,AbortSignal.timeout(11000)]);
      try{
        const {lease}=await ports.authorize({ticket,symbol,signal})??{};
        if(typeof lease!=='string'||!opaque.test(lease))return reject();
        await market.assertSessionActive(lease);
        signal.throwIfAborted();
        const response=await market.historyPage(lease,{symbol,period,from,to},signal);
        const verified=await ports.authorize({ticket,symbol,signal});
        if(verified?.lease!==lease)return reject();
        await market.assertSessionActive(lease);
        signal.throwIfAborted();
        if(!Array.isArray(response?.candles)||response.candles.length>128||
           !Array.isArray(response.uncertainGaps)||response.uncertainGaps.length>127||
           typeof response.status!=='string'||response.status.length>40||
           !(response.nextTo===null||pos(response.nextTo)))return reject();
        const candles=response.candles.map(({timestamp,open,high,low,close,volume})=>{
          if(!pos(timestamp)||![open,high,low,close,volume].every(Number.isFinite))
            throw Error('invalid_broker_row');
          return {timestamp,open,high,low,close,volume};
        });
        const uncertainGaps=response.uncertainGaps.map(({after,before})=>{
          if(!pos(after)||!pos(before)||after>=before)throw Error('invalid_broker_gap');
          return {after,before};
        });
        return Response.json({candles,uncertainGaps,nextTo:response.nextTo,status:response.status},{headers});
      }catch{return reject();}
    },
  };
}
