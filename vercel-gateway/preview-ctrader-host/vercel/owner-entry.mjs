import {Readable} from 'node:stream';
import {createReadonlyPreview} from './readonly.mjs';
import {createOwnerDeploymentRuntime} from './owner-runtime.mjs';
import {createOwnerDataRouter,ownerDataPaths} from '../read-data/owner-data-router.mjs';

const host='tradelab-ctrader-preview-ro.vercel.app';
const assetLinks='/.well-known/assetlinks.json';
const readiness='/auth/ctrader/preview34/readiness';
const appReturn='/tradelab-preview34/ctrader-return';
const connect='/auth/ctrader/preview34/owner-connect';
export const ownerConnectPaths=Object.freeze([connect,connect+'/readiness',connect+'/options',connect+'/verify']);
export const deploymentPaths=Object.freeze([assetLinks,readiness,appReturn,...ownerDataPaths]);
const noStore={'Cache-Control':'no-store','Referrer-Policy':'no-referrer',
  'X-Content-Type-Options':'nosniff','X-Frame-Options':'DENY'};
const denied=res=>{res.writeHead(404,noStore);res.end();};
const fields=['authorization','content-type','content-length','cookie','origin','sec-fetch-site'];

export function createOwnerDeploymentHandler({env=process.env,now=Date.now,
    loadRuntime=createOwnerDeploymentRuntime,allowOwnerConnect=false}={}){
  const paths=allowOwnerConnect===true?[...deploymentPaths,...ownerConnectPaths]:deploymentPaths;
  const readonly=createReadonlyPreview(env,now);
  let dispatch;
  return async (req,res)=>{
    const raw=req.url??'';
    const path=raw.split('?')[0];
    if(req.headers?.host!==host||raw.length>7000||raw.includes('#')||
       !paths.includes(path)||(req.headersDistinct?.host?.length??1)!==1)return denied(res);
    if(path===assetLinks||path===readiness){
      if(raw!==path||req.method!=='GET')return denied(res);
      return readonly(req,res);
    }
    const signal=new AbortController();
    const abort=()=>signal.abort();
    res.once('close',abort);
    try{
      if(!dispatch){
        // Use the existing certificate-only acceptance policy before doing
        // any Redis, broker or app-session work.
        let verified=false;
        await readonly({url:assetLinks,method:'GET',headers:{host}},{
          writeHead(status){verified=status===200;},end(){},
        });
        if(!dispatch){
          const runtime=verified?loadRuntime(env):null;
          if(!runtime)return denied(res);
          const data=createOwnerDataRouter({enabled:true,runtime});
          dispatch=allowOwnerConnect===true
            ? request=>ownerConnectPaths.includes(new URL(request.url).pathname)
                ? typeof runtime.ownerConnectRequest==='function'
                  ? runtime.ownerConnectRequest(request)
                  : new Response(null,{status:404})
                : data(request)
            : data;
        }
      }
      if(path===appReturn){
        if(raw!==path||req.method!=='GET')return denied(res);
        // Native App Links handle the fragment. The fallback never reads it,
        // includes no script, and redirects to no other origin.
        res.writeHead(200,{...noStore,'Content-Type':'text/html; charset=utf-8',
          'Content-Security-Policy':"default-src 'none'; frame-ancestors 'none'"});
        return res.end('<!doctype html><html lang="ar" dir="rtl"><meta charset="utf-8">'+
          '<title>TradeLab</title><p>ارجع إلى تطبيق TradeLab لإكمال الربط.</p></html>');
      }
      if(req.method!=='GET'&&req.method!=='POST')return denied(res);
      const headers=new Headers();
      for(const name of fields){
        const value=req.headers[name];
        if(value===undefined)continue;
        if(typeof value!=='string'||value.length>4096||
           (req.headersDistinct?.[name]?.length??1)!==1)return denied(res);
        headers.set(name,value);
      }
      const body=req.method==='POST'?{body:Readable.toWeb(req),duplex:'half'}:{};
      const result=await dispatch(new Request('https://'+host+raw,{
        method:req.method,headers,signal:signal.signal,...body,
      }));
      const bytes=Buffer.from(await result.arrayBuffer());
      if(signal.signal.aborted)return;
      const responseHeaders={...noStore,...Object.fromEntries(result.headers)};
      const cookies=result.headers.getSetCookie();
      if(cookies.length)responseHeaders['set-cookie']=cookies;
      res.writeHead(result.status,responseHeaders);
      res.end(bytes);
    }catch{if(!res.headersSent&&!res.destroyed)denied(res);}
    finally{res.removeListener('close',abort);}
  };
}

export default createOwnerDeploymentHandler();
