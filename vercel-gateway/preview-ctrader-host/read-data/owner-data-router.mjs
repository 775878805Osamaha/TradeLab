// Function dispatch for the dedicated owner deployment only. Platform
// rewrites must preserve the original URL; internal API aliases are invalid.
// Asset links and legacy diagnostic sessions are deliberately not routed here.
const origin='https://tradelab-ctrader-preview-ro.vercel.app';
const auth='/auth/ctrader/preview34';
const routes=new Map([
  [auth+'/data-start',['startRequest',new Set(['GET','POST'])]],
  [auth+'/callback',['callbackRequest',new Set(['GET'])]],
  [auth+'/data-redeem',['redeemRequest',new Set(['POST'])]],
  ['/v1/owner-read/symbols',['symbolsRequest',new Set(['GET'])]],
  ['/v1/owner-read/ticket',['ticketRequest',new Set(['POST'])]],
  ['/v1/owner-read/history',['historyRequest',new Set(['GET'])]],
  ['/v1/owner-read/session',['sessionRequest',new Set(['GET'])]],
  ['/v1/owner-read/snapshot',['snapshotRequest',new Set(['GET'])]],
  ['/v1/owner-read/session/revoke',['sessionRevokeRequest',new Set(['POST'])]],
]);
export const ownerDataPaths=Object.freeze([...routes.keys()]);
const reject=()=>new Response(null,{status:404,headers:{'Cache-Control':'no-store',
  'Referrer-Policy':'no-referrer','X-Content-Type-Options':'nosniff'}});

export function createOwnerDataRouter({enabled=false,runtime}={}){
  if(typeof enabled!=='boolean'||enabled&&[...routes.values()].some(([key])=>typeof runtime?.[key]!=='function'))
    throw Error('owner_data_router_configuration');
  return async request=>{
    if(!enabled)return reject();
    try{
      const url=new URL(request.url),route=routes.get(url.pathname);
      if(url.origin!==origin||url.username||url.password||url.hash||
         !route?.[1].has(request.method))return reject();
      return await runtime[route[0]](request);
    }catch{return reject();}
  };
}
