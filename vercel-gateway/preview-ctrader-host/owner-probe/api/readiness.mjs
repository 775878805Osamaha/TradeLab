import readonly from '../../vercel/readonly.mjs';
export default function readiness(req,res){
  const u=new URL(req.url,'https://preview.invalid');
  const path='/auth/ctrader/preview34/readiness';
  if([path,'/api/readiness'].includes(u.pathname) && !u.search) req.url=path;
  return readonly(req,res);
}
