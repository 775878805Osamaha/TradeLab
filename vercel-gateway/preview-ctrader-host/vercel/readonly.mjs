// Separate staging deployment, permanently disabled for account operations.
// No secrets, order actions, provider sessions, or production API import.
import { createPreviewCTraderHandler } from '../host.mjs';

const handler = createPreviewCTraderHandler({enabled:false});
const paths = Object.freeze({
  ready: '/auth/ctrader/preview34/readiness',
  start: '/auth/ctrader/preview34/start',
  callback: '/auth/ctrader/preview34/callback',
  redeem: '/auth/ctrader/preview34/redeem',
  return: '/tradelab-preview34/ctrader-return',
  links: '/.well-known/assetlinks.json',
  accounts: '/v1/accounts',
  symbols: '/v1/symbols',
  candles: '/v1/candles',
});

export default function readOnlyPreview(req,res) {
  const url = new URL(req.url ?? '/', 'http://preview.internal');
  const tokens = url.searchParams.getAll('__tl');
  if (tokens.length === 1 && Object.hasOwn(paths,tokens[0]) &&
      (url.pathname === '/api/readonly' || url.pathname === paths[tokens[0]])) {
    url.searchParams.delete('__tl');
    req.url = paths[tokens[0]] + (url.searchParams.size ? '?' + url.searchParams : '');
  }
  return handler(req,res);
}
