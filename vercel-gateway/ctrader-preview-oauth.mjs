// Unmounted Stage 34 protocol. Never import this into production route dispatch
// until the dedicated cTrader client, App Link and signer have been approved.
import { createHash, createHmac } from 'node:crypto';
import { randomToken, hash, constantTimeMatch, sealedCodec } from './session.mjs';

const profiles = Object.freeze({
  legacy: Object.freeze({pkg:'com.tradelab.engineeringpreview34', audience:'tradelab.preview34.ctrader'}),
  integrated: Object.freeze({pkg:'com.tradelab.integratedpreview.ctrader', audience:'tradelab.integratedpreview.ctrader'}),
});
const WEB_CALLBACK = '/auth/ctrader/preview34/callback';
const APP_RETURN = '/tradelab-preview34/ctrader-return';
const flowMs = 10 * 60 * 1000;
const handoffMs = 2 * 60 * 1000;
const codeClaimMs = 120_000; // Spotware codes expire after one minute.
const maxSessionMs = 60 * 60 * 1000;
const tokenPattern = /^[A-Za-z0-9_-]{43}$/;
const sealedPattern = /^[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$/;
const hexFingerprint = /^([A-F0-9]{2}:){31}[A-F0-9]{2}$/;
const validNonce = (s) => typeof s === 'string' && tokenPattern.test(s);
const bounded = (s, n) => typeof s === 'string' && s.length > 0 &&
  s.length <= n && !/[\u0000-\u0020\u007f]/u.test(s);
const validSealed = (s) => bounded(s, 6144) && sealedPattern.test(s) &&
  s.split('.').every(part=>Buffer.from(part,'base64url').toString('base64url') === part);
const fail = () => { throw new Error('invalid_preview_credential'); };

function requireDedicatedOrigin(value) {
  let u;
  try { u = new URL(value); } catch { throw new Error('invalid_preview_origin'); }
  if (u.protocol !== 'https:' || u.origin !== value || u.username || u.password ||
      u.port || !/^(?:[a-z0-9-]+\.)+[a-z][a-z0-9-]+$/.test(u.hostname) ||
      u.hostname.endsWith('.localhost')) throw new Error('invalid_preview_origin');
  return u.origin;
}

const fields = {
  flow:new Set(['v','aud','type','scope','nonce','issued','expires','stateHash','challenge']),
  handoff:new Set(['v','aud','type','scope','nonce','issued','expires','challenge','access','until']),
  session:new Set(['v','aud','type','scope','nonce','issued','expires','access']),
};

function shape(item, type, now, maxAge, audience) {
  if (!item || Object.keys(item).length !== fields[type].size ||
      Object.keys(item).some(key=>!fields[type].has(key)) || item.v !== 1 || item.aud !== audience || item.type !== type ||
      item.scope !== 'accounts' || !validNonce(item.nonce) ||
      !Number.isSafeInteger(item.issued) || !Number.isSafeInteger(item.expires) ||
      item.issued > now || item.expires <= now ||
      item.expires <= item.issued || item.expires - item.issued > maxAge) fail();
  return item;
}

function brokerLease(value, now) {
  if (!value || !bounded(value.access, 1536) ||
      !Number.isSafeInteger(value.until) || value.until <= now ||
      value.until - now > 90 * 86400000) fail();
  return {access: value.access, until: value.until};
}

/**
 * A future host must pass a production-distinct origin and credentials from a
 * trusted allowlist. claimOnce(namespace, nonce, expires) must atomically
 * acquire an absent key across instances and retain it through expires.
 * No in-memory replay guard or provider exchange is implemented by default.
 */
export function createPreview34OAuth(config, services) {
  if (config?.enabled !== true) throw new Error('preview_oauth_disabled');
  const { clientId, signer } = config;
  const profile = config.profile === undefined ? 'legacy' : config.profile;
  if (profile !== 'legacy' && profile !== 'integrated') throw new Error('invalid_preview_configuration');
  const {pkg, audience} = profiles[profile];
  const origin = requireDedicatedOrigin(config.origin);
  const productionOrigin = requireDedicatedOrigin(config.productionOrigin);
  if (origin === productionOrigin ||
      typeof clientId !== 'string' || !/^[0-9]{1,24}$/.test(clientId) ||
      typeof config.productionClientId !== 'string' ||
      !/^[0-9]{1,24}$/.test(config.productionClientId) ||
      clientId === config.productionClientId ||
      config.packageName !== pkg || typeof signer !== 'string' ||
      !hexFingerprint.test(signer) ||
      typeof services?.exchange !== 'function' ||
      typeof services?.claimOnce !== 'function') throw new Error('invalid_preview_configuration');
  // Scope even accidentally reused material to these isolated credential
  // types. Deployment additionally requires physically different secrets.
  if (typeof config.encryptionSalt !== 'string' ||
      !/^[A-Za-z0-9+/]{43}=$/.test(config.encryptionSalt)) throw new Error('invalid_preview_configuration');
  const derivedSalt = createHash('sha256').update(audience + '\0')
    .update(Buffer.from(config.encryptionSalt,'base64')).digest('base64');
  const codeKey = createHmac('sha256', Buffer.from(derivedSalt,'base64'))
    .update('tradelab-preview-oauth-code-v1\0' + clientId).digest();
  const codec = sealedCodec(derivedSalt, config.brokerSecret);
  const now = services.now ?? Date.now;
  const exchange = services.exchange.bind(services);
  const claimOnce = services.claimOnce.bind(services);
  const callbackUri = origin + WEB_CALLBACK;
  const returnUri = origin + APP_RETURN;
  function seal(type, issued, expires, extra) {
    return codec.seal({...extra,v:1,aud:audience,type,scope:'accounts',
      nonce:randomToken(),issued,expires});
  }
  function open(token, type, maxAge, at) {
    if (!validSealed(token)) fail();
    let decoded;
    try { decoded = codec.open(token); } catch { fail(); }
    return shape(decoded, type, at, maxAge, audience);
  }
  async function reserve(type, item) {
    if (await claimOnce(audience + '.' + type, item.nonce, item.expires) !== true) fail();
  }
  function begin(challenge) {
    if (!validNonce(challenge)) fail();
    const at = now(), state = randomToken();
    const cookie = seal('flow',at,at+flowMs,{challenge,stateHash:hash(state)});
    const url = new URL('https://id.ctrader.com/my/settings/openapi/grantingaccess/');
    for (const [key,value] of Object.entries({client_id:clientId,redirect_uri:callbackUri,
      scope:'accounts',product:'web',state})) url.searchParams.set(key,value);
    return {url:url.href,cookie,maxAge:flowMs/1000};
  }
  async function callback({cookie,state,code}) {
    const at = now();
    const flow = open(cookie,'flow',flowMs,at);
    if (!validNonce(state) || !bounded(code,2048) || !validNonce(flow.challenge) ||
        !constantTimeMatch(flow.stateHash,hash(state))) fail();
    await reserve('flow',flow);
    const beforeExchange = now();
    if (beforeExchange >= flow.expires) fail();
    // One authorization code across all valid flows and gateway instances.
    // Claim before any remote call, even if the exchange subsequently fails.
    const codeId = createHmac('sha256',codeKey).update(code).digest('base64url');
    if (await claimOnce(audience + '.code',codeId,beforeExchange+codeClaimMs) !== true ||
        now() >= flow.expires) fail();
    const leased = await exchange({code,redirectUri:callbackUri,scope:'accounts'});
    const completed = now();
    if (completed >= flow.expires) fail();
    if (leased?.scope !== 'accounts') fail();
    const tokens = brokerLease(leased,completed);
    const ticket = seal('handoff',completed,Math.min(tokens.until,completed+handoffMs),
      {...tokens,challenge:flow.challenge});
    const link = new URL(returnUri);
    // Fragments are not sent to the HTTPS server on a browser fallback.
    link.hash = new URLSearchParams({ticket}).toString();
    return {link:link.href};
  }
  async function redeem({ticket,verifier}) {
    const at = now();
    const handoff = open(ticket,'handoff',handoffMs,at);
    if (!validNonce(verifier) || !validNonce(handoff.challenge) ||
        !constantTimeMatch(handoff.challenge,hash(verifier))) fail();
    const tokenFields = brokerLease(handoff,at);
    await reserve('handoff',handoff);
    const completed = now();
    if (completed >= handoff.expires || completed >= tokenFields.until) fail();
    // No refresh value in a preview session; the dedicated gateway gets a
    // read-only access lease and expires it, requiring explicit reconnect.
    return {sessionToken:seal('session',completed,Math.min(tokenFields.until,completed+maxSessionMs),
      {access:tokenFields.access}),permission:'read_only'};
  }
  function readOnlyLease(token) {
    const lease = open(token,'session',maxSessionMs,now());
    if (!bounded(lease.access,1536) || 'refresh' in lease) fail();
    return {access:lease.access,expires:lease.expires,scope:'accounts'};
  }
  const association = [{
    relation:['delegate_permission/common.handle_all_urls'],
    target:{namespace:'android_app',package_name:pkg,sha256_cert_fingerprints:[signer]},
  }];
  return {begin,callback,redeem,readOnlyLease,callbackUri,returnUri,association};
}
