// Separate staging deployment, permanently disabled for account operations.
// No secrets, order actions, provider sessions, or production API import.
import {X509Certificate} from 'node:crypto';
import {createPreviewCTraderHandler, packageName} from '../host.mjs';

const handler = createPreviewCTraderHandler({enabled:false});
const publicHost = 'tradelab-ctrader-preview-ro.vercel.app';
const links = '/.well-known/assetlinks.json';
const paths = Object.freeze({
  ready: '/auth/ctrader/preview34/readiness',
  start: '/auth/ctrader/preview34/start',
  callback: '/auth/ctrader/preview34/callback',
  redeem: '/auth/ctrader/preview34/redeem',
  return: '/tradelab-preview34/ctrader-return',
  links,
  accounts: '/v1/accounts',
  symbols: '/v1/symbols',
  candles: '/v1/candles',
});


function approvedCertificate(env) {
  const encoded = env.PREVIEW_CTRADER_STAGE_LINKS_CERT_DER_B64;
  if (env.VERCEL_ENV !== 'production' ||
      env.PREVIEW_CTRADER_STAGE_LINKS_SIGNER_VERIFIED !== 'true' ||
      typeof encoded !== 'string' || !encoded.length || encoded.length > 8192) return null;
  try {
    const der = Buffer.from(encoded, 'base64');
    if (der.toString('base64') !== encoded) return null;
    const cert = new X509Certificate(der);
    if (!cert.raw.equals(der) || cert.ca || /Android Debug/i.test(cert.subject+' '+cert.issuer)) return null;
    const validFrom = Date.parse(cert.validFrom), validTo = Date.parse(cert.validTo);
    if (!Number.isFinite(validFrom) || !Number.isFinite(validTo) || validFrom >= validTo) return null;
    return {fingerprint:cert.fingerprint256,validFrom,validTo};
  } catch { return null; }
}

export function createReadonlyPreview(env = process.env, now = Date.now) {
  const approved = approvedCertificate(env);
  return function readOnlyPreview(req,res) {
    const url = new URL(req.url ?? '/', 'http://preview.internal');
    const tokens = url.searchParams.getAll('__tl');
    if (tokens.length === 1 && Object.hasOwn(paths,tokens[0]) &&
        (url.pathname === '/api/readonly' || url.pathname === paths[tokens[0]])) {
      url.searchParams.delete('__tl');
      req.url = paths[tokens[0]] + (url.searchParams.size ? '?' + url.searchParams : '');
    }
    if (req.method === 'GET' && req.url === links && req.headers?.host === publicHost && approved) {
      const time = now();
      if (Number.isFinite(time) && time >= approved.validFrom && time < approved.validTo) {
        res.writeHead(200, {'Content-Type':'application/json; charset=utf-8','Cache-Control':'no-store',
          'X-Content-Type-Options':'nosniff','Referrer-Policy':'no-referrer'});
        return res.end(JSON.stringify([{relation:['delegate_permission/common.handle_all_urls'],target:{
          namespace:'android_app',package_name:packageName,sha256_cert_fingerprints:[approved.fingerprint]}}]));
      }
    }
    return handler(req,res);
  };
}

export default createReadonlyPreview();
