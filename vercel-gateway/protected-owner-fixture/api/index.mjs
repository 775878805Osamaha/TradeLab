// Deliberately synthetic: no OAuth, redirects, user input, network, or secrets.
const previewHost=/^tradelab-ctrader-preview(?:-ro)?-[a-z0-9]+-775878805osamaha\.vercel\.app$/;
const security=Object.freeze({'Cache-Control':'no-store','Referrer-Policy':'no-referrer',
  'X-Content-Type-Options':'nosniff','X-Frame-Options':'DENY',
  'Content-Security-Policy':"default-src 'none'; frame-ancestors 'none'; form-action 'none'; base-uri 'none'"});
const paths=Object.freeze({
  '/.well-known/assetlinks.json':'links',
  '/auth/ctrader/preview34/owner-connect':'page',
  '/auth/ctrader/preview34/owner-connect/readiness':'readiness',
  '/auth/ctrader/preview34/owner-connect/options':'options',
  '/auth/ctrader/preview34/owner-connect/verify':'verify',
  '/auth/ctrader/preview34/callback':'callback',
  '/tradelab-preview34/ctrader-return':'return',
});
const staticPages=Object.freeze({
  page:'<!doctype html><meta charset="utf-8"><title>TradeLab protected fixture</title><p>Test fixture only. Account connection is disabled.</p>',
  return:'<!doctype html><meta charset="utf-8"><title>TradeLab protected fixture</title><p>Test fixture only. No account session exists.</p>',
});
export function createHandler(env=process.env){
  return (req,res)=>{
    const send=(status,contentType,body)=>{
      res.writeHead(status,{...security,...(contentType?{'Content-Type':contentType}:{})});
      return res.end(body);
    };
    const denied=()=>send(404);
    if(env.VERCEL_ENV!=='preview'||!previewHost.test(env.VERCEL_URL??'')||
       req.headers?.host!==env.VERCEL_URL||(req.headersDistinct?.host?.length??1)!==1||
       req.method!=='GET'||typeof req.url!=='string')return denied();
    // Vercel may expose the original pathname or the rewritten function URL.
    // Either representation must be exact, with no untrusted query fields.
    const rewrite=/^\/api\/index\?fixture_route=(links|page|readiness|options|verify|callback|return)$/.exec(req.url);
    const route=Object.hasOwn(paths,req.url)?paths[req.url]:rewrite?.[1];
    if(route==='readiness')return send(200,'application/json; charset=utf-8',JSON.stringify({
      enabled:false,fixture:true,scope:'accounts',ownerOAuthQualified:false,
      authorizationOrigin:'https://id.ctrader.com',
      authorizationPath:'/my/settings/openapi/grantingaccess/',
    }));
    if(route==='links')return send(200,'application/json; charset=utf-8','[]');
    if(route==='page'||route==='return')return send(200,'text/html; charset=utf-8',staticPages[route]);
    return denied();
  };
}
export default createHandler();
