import {trustedAdmission} from '../../preview-ctrader-host/vercel/trusted-admission.mjs';
import {checkLease,probeReadScope} from '../vault-check.mjs';
import {deploymentPaths,ownerConnectPaths} from '../../preview-ctrader-host/vercel/owner-entry.mjs';
import {createOwnerSelfServiceCandidate} from '../../preview-ctrader-host/vercel/owner-self-service-candidate.mjs';
const health='/auth/ctrader/preview34/owner-connect/health';
const routes=new Set([...deploymentPaths,...ownerConnectPaths,health]);
const ready=ownerConnectPaths[1];
const headers={'Content-Type':'application/json','Cache-Control':'no-store','Referrer-Policy':'no-referrer','X-Content-Type-Options':'nosniff'};
export function gateway({env=process.env,admission}={}){
  // Admission is a trusted server object only. Never trust an HTTP flag or a
  // deployment variable as proof of owner identity or provider readiness.
  const production=env.VERCEL_ENV==='production';
  const host=production?'tradelab-ctrader-preview-ro.vercel.app':env.VERCEL_URL;
  const dispatch=production&&admission?createOwnerSelfServiceCandidate({...trustedAdmission(admission),env}):null;
  return function handle(req,res){
    const deny=(status,reason)=>{res.writeHead(status,headers);res.end(JSON.stringify({error:reason}));};
    const raw=req.url??'', path=raw.split('?')[0];
    if(!host||req.headers?.host!==host||!routes.has(path)||raw.includes('#')||
       (req.headersDistinct?.host?.length??1)!==1)return deny(404,'not_found');
    if(path===ready&&(req.method!=='GET'||raw!==ready||req.headers.authorization!==undefined))
      return deny(404,'not_found');
    if(path===health){
      if(env.VERCEL_ENV!=='preview'||raw!==health||req.method!=='GET'||
         req.headers.authorization!==undefined)return deny(404,'not_found');
      if(env.VERCEL_PROJECT_ID)return Promise.all([checkLease(env),probeReadScope(env)]).then(([ok,storage])=>diagnostic(res,ok,storage));
      return diagnostic(res);
    }
    if(dispatch)return dispatch(req,res);
    if(env.VERCEL_ENV==='preview'&&req.method==='GET'&&raw===ready){
      res.writeHead(503,headers);
      return res.end(JSON.stringify({enabled:false,protocol:'tradelab.ctrader.owner-connect.v1',
        scope:'accounts',ownerVerification:'passkey_uv_required',demoOnly:true}));
    }
    return deny(503,'owner_unavailable');
  };
}
function diagnostic(res,leaseMemoryCheck,storage='not_checked'){
  res.writeHead(200,headers);
  res.end(JSON.stringify({leaseMemoryCheck,routing:'ok',ownerAccess:'disabled',provider:'not_checked',
    storage,scope:'accounts',demoOnly:true}));
}
export default gateway();
