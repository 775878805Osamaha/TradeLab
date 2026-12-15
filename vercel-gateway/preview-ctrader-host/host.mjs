import { createPreview34OAuth } from '../ctrader-preview-oauth.mjs';

export const packageName = 'com.tradelab.integratedpreview.ctrader';
export const prefix = '/auth/ctrader/preview34';
export const returnPath = '/tradelab-preview34/ctrader-return';
const registeredVercelOrigin = 'https://tradelab-ctrader-preview-ro.vercel.app';
const registeredVercelApplicationId = '46509';
const protocol = 'tradelab.preview34.ctrader.v1';
const cookieName = '__Host-tl_ctrader_preview';
const headers = Object.freeze({
  'Cache-Control': 'no-store',
  'Referrer-Policy': 'no-referrer',
  'X-Content-Type-Options': 'nosniff',
  'X-Frame-Options': 'DENY',
  'Content-Security-Policy': "default-src 'none'; base-uri 'none'; frame-ancestors 'none'; form-action 'none'",
});
const frames = Object.freeze({M1:1,M2:2,M3:3,M4:4,M5:5,M10:6,M15:7,M30:8,H1:9,H4:10,H12:11});
const maxMs = 2147483646000;
const enabledRoutes = new Set(['/v1/accounts','/v1/symbols','/v1/candles']);
class HttpError extends Error {
  constructor(status, label) { super(label); this.status = status; }
}
function only(url, keys) {
  const actual = [...url.searchParams.keys()];
  if (keys.length !== actual.length || actual.some(k => !keys.includes(k)) ||
      keys.some(k => url.searchParams.getAll(k).length !== 1)) {
    throw new HttpError(400, 'invalid_request');
  }
}
function int(url, key, low, high) {
  const value = url.searchParams.get(key);
  if (value == null || !/^(?:0|[1-9][0-9]{0,15})$/.test(value))
    throw new HttpError(400,'invalid_request');
  const parsed = Number(value);
  if (!Number.isSafeInteger(parsed) || parsed < low || parsed > high)
    throw new HttpError(400,'invalid_request');
  return parsed;
}
function cookie(value, maxAge) {
  return `${cookieName}=${value}; Max-Age=${maxAge}; Path=/; Secure; HttpOnly; SameSite=Lax`;
}
function cookieValue(value) {
  const items = (value ?? '').split(';').map(s => s.trim())
    .filter(s => s.startsWith(cookieName + '='));
  if (items.length !== 1) throw new HttpError(400,'invalid_request');
  return items[0].slice(cookieName.length + 1);
}
function reply(res, code, content, extra = {}) {
  res.writeHead(code, {...headers, 'Content-Type':'application/json; charset=utf-8', ...extra});
  res.end(JSON.stringify(content));
}
function redirect(res, target, extras) {
  res.writeHead(302,{...headers, Location:target, ...extras});
  res.end();
}
async function redeemBody(req) {
  if (!/^application\/json(?:\s*;\s*charset=utf-8)?$/i.test(req.headers['content-type'] ?? ''))
    throw new HttpError(415,'invalid_request');
  let bytes = 0;
  const chunks = [];
  for await (const chunk of req) {
    bytes += chunk.length;
    if (bytes > 8192) throw new HttpError(413,'invalid_request');
    chunks.push(chunk);
  }
  const body = Buffer.concat(chunks).toString('utf8');
  // Reject extra, repeated or escaped field names; both values are ASCII tokens.
  const pattern = /^\s*\{\s*"([a-z]+)"\s*:\s*"([A-Za-z0-9_.-]{1,6144})"\s*,\s*"([a-z]+)"\s*:\s*"([A-Za-z0-9_.-]{1,6144})"\s*\}\s*$/u;
  const match = body.match(pattern);
  if (!match || match[1] === match[3] || !['ticket','verifier'].includes(match[1]) ||
      !['ticket','verifier'].includes(match[3])) throw new HttpError(400,'invalid_request');
  return Object.fromEntries([[match[1],match[2]],[match[3],match[4]]]);
}
function optionalHost(config) {
  if (config.enabled !== true) return null;
  const hostname = config.origin ? new URL(config.origin).hostname : '';
  // The portal application number records the approved callback; it is not
  // a substitute for verifying the separately configured OAuth client ID.
  const verifiedRegisteredVercel = config.origin === registeredVercelOrigin &&
    config.registeredApplicationId === registeredVercelApplicationId &&
    config.registeredCallback === registeredVercelOrigin + prefix + '/callback';
  if (config.originVerified !== true || config.signerVerified !== true ||
      config.providerVerified !== true ||
      !/^[A-F0-9]{2}(?::[A-F0-9]{2}){31}$/.test(config.signer ?? '') ||
      !hostname || (hostname.endsWith('.vercel.app') && !verifiedRegisteredVercel) ||
      hostname.endsWith('.example') || hostname.endsWith('.invalid'))
    throw new Error('preview_activation_unverified');
  return config.origin;
}

/** Separate handler, never invoked by the production gateway. */
export function createPreviewCTraderHandler(config, ports = {}) {
  const origin = optionalHost(config);
  if (origin && (typeof ports.accounts !== 'function' ||
      typeof ports.symbols !== 'function' || typeof ports.candles !== 'function'))
    throw new Error('preview_market_not_configured');
  const oauth = origin && createPreview34OAuth({...config, profile:'integrated', packageName}, ports);
  return async (req, res) => {
    try {
      // Only an origin-form path is accepted; neither Host nor forwarding
      // headers can rewrite the configured OAuth or App Link destinations.
      const target = req.url ?? '';
      if (target.length > 8192 || !target.startsWith('/') || target.startsWith('//') ||
          target.includes('\\') || target.includes('#') || target.split('?')[0].includes('%') ||
          /(?:^|\/)\.{1,2}(?:\/|\?|$)/.test(target))
        throw new HttpError(400,'invalid_request');
      const url = new URL(target, 'https://preview.internal');
      const path = url.pathname;
      if (req.method === 'GET' && path === prefix+'/readiness') {
        only(url, []);
        return reply(res,200,{protocol,enabled:!!oauth,scope:'accounts',readOnly:true});
      }
      if (!oauth) throw new HttpError(404,'not_found');
      if (req.method === 'GET' && path === '/.well-known/assetlinks.json') {
        only(url, []); return reply(res,200,oauth.association);
      }
      if (req.method === 'GET' && path === returnPath) {
        only(url, []);
        res.writeHead(200,{...headers,'Content-Type':'text/plain; charset=utf-8'});
        return res.end('Open TradeLab Integrated Preview. If the app did not open, verify Android App Links and reconnect from TradeLab.');
      }
      if (req.method === 'GET' && path === prefix+'/start') {
        only(url,['challenge']);
        const {url: to, cookie: state, maxAge} = oauth.begin(url.searchParams.get('challenge'));
        return redirect(res,to,{'Set-Cookie':cookie(state,maxAge)});
      }
      if (req.method === 'GET' && path === prefix+'/callback') {
        const expired = {'Set-Cookie':cookie('',0)};
        try {
          only(url,['state','code']);
          const {link} = await oauth.callback({
            cookie:cookieValue(req.headers.cookie),state:url.searchParams.get('state'),
            code:url.searchParams.get('code'),
          });
          return redirect(res,link,expired);
        } catch {
          return reply(res,400,{error:'invalid_preview_credential'},expired);
        }
      }
      if (req.method === 'POST' && path === prefix+'/redeem') {
        only(url,[]);
        return reply(res,200,await oauth.redeem(await redeemBody(req)));
      }
      if (req.method !== 'GET' || !enabledRoutes.has(path)) throw new HttpError(404,'not_found');
      let lease;
      try {
        const bearer = req.headers.authorization;
        if (typeof bearer !== 'string' || !bearer.startsWith('Bearer ')) throw new Error();
        lease = oauth.readOnlyLease(bearer.slice(7));
      } catch {
        throw new HttpError(401,'invalid_session');
      }
      if (path === '/v1/accounts') {
        only(url, []);
        return reply(res,200,{accounts:await ports.accounts(lease.access)});
      }
      const candle = path === '/v1/candles';
      const older = candle && url.searchParams.has('page');
      only(url,candle ? ['accountId','symbolId','period','from','to','count',...(older ? ['page'] : [])] : ['accountId']);
      if (older && url.searchParams.get('page') !== 'older')
        throw new HttpError(400,'invalid_candle_page');
      const id = int(url,'accountId',1,Number.MAX_SAFE_INTEGER);
      const accounts = await ports.accounts(lease.access);
      const entry = accounts.find(a => a.accountId === String(id));
      if (!entry) throw new HttpError(403,'account_not_authorized');
      if (!candle) return reply(res,200,{accountId:String(id),symbols:await ports.symbols(entry,lease.access)});
      const symbolId = int(url,'symbolId',1,Number.MAX_SAFE_INTEGER);
      const period = url.searchParams.get('period');
      if (!Object.hasOwn(frames, period)) throw new HttpError(400,'unsupported_period');
      const from = int(url,'from',0,maxMs), to = int(url,'to',from,maxMs);
      const count = int(url,'count',1,older ? 128 : 1000);
      if (to-from > 90*86400000) throw new HttpError(400,'invalid_request');
      const page = await ports.candles(entry,lease.access,symbolId,frames[period],from,to,count,{older});
      if (!Array.isArray(page?.candles) || typeof page.hasMore !== 'boolean' ||
          page.candles.length > count || (page.hasMore && !page.candles.length) ||
          ((older || page.queryMode != null) && page.queryMode !== 'count_back'))
        throw new Error('invalid_preview_candle_page');
      return reply(res,200,{accountId:String(id),symbolId:String(symbolId),period,
        source:'ctrader',candles:page.candles,hasMore:page.hasMore,
        ...(page.queryMode === 'count_back' ? {queryMode:page.queryMode} : {})});
    } catch (err) {
      if (res.headersSent) return res.end();
      if (err instanceof HttpError) return reply(res,err.status,{error:err.message});
      if (err?.message === 'invalid_preview_credential')
        return reply(res,400,{error:'invalid_preview_credential'});
      return reply(res,503,{error:'preview_service_unavailable'});
    }
  };
}
