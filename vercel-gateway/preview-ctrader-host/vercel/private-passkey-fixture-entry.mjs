// Offline only; a Node launcher cannot acquire test ports from an HTTP request.
import {Readable} from 'node:stream';
import {createOwnerPasskeyProof,ownerPasskeyOrigin} from '../read-data/owner-passkey-proof.mjs';
import {createPrivateOwnerConnectFixture} from '../../scripts/owner-connect-fixture.mjs';
const prefix='/auth/ctrader/preview34/owner-connect';
const methods=new Map([['/readiness','GET'],['/options','POST'],['/verify','POST']]);
const copied=['origin','sec-fetch-site','content-type','content-length','cookie'];
const host=new URL(ownerPasskeyOrigin).host;
const safe={'Cache-Control':'no-store','Referrer-Policy':'no-referrer',
  'X-Content-Type-Options':'nosniff','Content-Security-Policy':"default-src 'none'; frame-ancestors 'none'"};
const deny=(_req,res)=>{res.writeHead(404,safe);res.end();};
export default deny;
export function composeOfflineOwnerPasskeyFunction({store,now,createOfflineFlow,qualifiedFixture,authorizeBrowser}={}){
  if(typeof createOfflineFlow!=='function')throw Error('private_owner_connect_fixture_config');
  const proof=createOwnerPasskeyProof({store,now});
  const dispatch=createPrivateOwnerConnectFixture({proof,flow:createOfflineFlow(proof),
    qualifiedFixture,authorizeBrowser});
  return async function offline(req,res){
    if(typeof req.url!=='string'||!req.url.startsWith(prefix)||
       !methods.has(req.url.slice(prefix.length))||methods.get(req.url.slice(prefix.length))!==req.method||
       req.headers?.host!==host||(req.headersDistinct?.host?.length??1)!==1||
       req.headers.authorization!==undefined)return deny(req,res);
    const headers=new Headers();
    const cancel=new AbortController();
    const abort=()=>cancel.abort();
    res.once('close',abort);
    try{
      for(const name of copied){
        const v=req.headers[name];
        if(v===undefined)continue;
        if(typeof v!=='string'||v.length>4096||(req.headersDistinct?.[name]?.length??1)!==1)
          return deny(req,res);
        headers.set(name,v);
      }
      const body=req.method==='POST'?{body:Readable.toWeb(req),duplex:'half'}:{};
      const result=await dispatch(new Request(ownerPasskeyOrigin+req.url,{
        method:req.method,headers,signal:cancel.signal,...body,
      }));
      const bytes=Buffer.from(await result.arrayBuffer());
      if(cancel.signal.aborted)return;
      const responseHeaders=Object.fromEntries(result.headers);
      delete responseHeaders['set-cookie'];
      const cookies=result.headers.getSetCookie();
      if(cookies.length)responseHeaders['Set-Cookie']=cookies;
      res.writeHead(result.status,responseHeaders);
      res.end(bytes);
    }catch{if(!res.headersSent&&!res.destroyed)deny(req,res);}
    finally{res.removeListener('close',abort);}
  };
}
