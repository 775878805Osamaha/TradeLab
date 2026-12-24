// Only the closed Preview transport. No credentials, ticket issuer or broker.
import {createForegroundVercelServer} from '../../preview-ctrader-host/read-data/foreground-vercel.mjs';
const server=createForegroundVercelServer({enabled:false,previewProbeHost:
  process.env.VERCEL_ENV==='preview'?process.env.VERCEL_URL:null});
server.listen(3000);
