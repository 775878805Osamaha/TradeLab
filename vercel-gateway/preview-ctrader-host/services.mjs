import { createHash } from 'node:crypto';

const redisNamespace = /^tradelab\.integratedpreview\.ctrader\.(?:flow|code|data_code|handoff|owner_invite)$/;
const noncePattern = /^[A-Za-z0-9_-]{43}$/;
const accountListOperation = 2149; // Open API GetAccountListByAccessTokenReq
const viewScope = value => value === 0 || value === '0' || value === 'SCOPE_VIEW';

export function redisClaimOnce({origin, token, fetcher = fetch, now = Date.now}) {
  const endpoint = new URL(origin);
  if (endpoint.origin !== origin || endpoint.protocol !== 'https:' ||
      !/^[a-z0-9-]+\.upstash\.io$/.test(endpoint.hostname) ||
      typeof token !== 'string' || token.length < 16 || /\s/.test(token))
    throw new Error('preview_claim_store_configuration');
  return async (namespace,nonce,expires) => {
    const remaining = expires - now();
    if (!redisNamespace.test(namespace) || !noncePattern.test(nonce) ||
        !Number.isSafeInteger(remaining) || remaining <= 0 || remaining > (namespace === 'tradelab.integratedpreview.ctrader.owner_invite' ? 2700000 : 600000)) return false;
    // Durable atomic test-and-set with TTL, not GET followed by SET. Store only
    // a digest of the namespace + nonce, never a ticket or user credential.
    const key = 'tl-preview:' + createHash('sha256').update(namespace+'\0'+nonce).digest('hex');
    const response = await fetcher(origin,{
      method:'POST', headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},
      body:JSON.stringify(['SET',key,'1','NX','PX',String(remaining+60000)]),
      redirect:'error', signal:AbortSignal.timeout(3000), cache:'no-store',
    });
    if (!response.ok) throw new Error('preview_claim_store_unavailable');
    const result = await response.json();
    if (result?.result !== 'OK' && result?.result !== null)
      throw new Error('preview_claim_store_unavailable');
    return result.result === 'OK';
  };
}

export function createStrictBrokerPorts({upstream, clientId, clientSecret, fetcher = fetch, now = Date.now}) {
  const accountCache = new Map();
  async function accounts(access) {
    const digest = createHash('sha256').update(access).digest('hex');
    const cached = accountCache.get(digest);
    if (cached && cached.until > now()) return cached.rows;
    const samples = await Promise.allSettled([false,true].map(isLive =>
      upstream.channel(isLive).request(accountListOperation,{accessToken:access})));
    const valid = samples.filter(sample => sample.status === 'fulfilled').map(sample => sample.value);
    // Missing scope is NOT interpreted as view-only. An affirmative trade
    // scope on either responding host also fails the whole lease.
    if (!valid.length || valid.some(payload => !viewScope(payload?.permissionScope) ||
        !Array.isArray(payload.ctidTraderAccount))) throw new Error('preview_broker_view_not_attested');
    const merged = new Map();
    for (const payload of valid) {
      for (const row of payload.ctidTraderAccount) {
        if (typeof row?.isLive !== 'boolean') throw new Error('preview_broker_account_metadata');
        const accountId = String(row.ctidTraderAccountId ?? '');
        if (!/^[1-9][0-9]{0,15}$/.test(accountId) ||
            !Number.isSafeInteger(Number(accountId))) throw new Error('preview_broker_account_metadata');
        if (merged.has(accountId) && merged.get(accountId).isLive !== row.isLive)
          throw new Error('preview_broker_account_conflict');
        merged.set(accountId,Object.freeze({accountId,isLive:row.isLive,
          broker:typeof row.brokerTitleShort === 'string' ? row.brokerTitleShort.slice(0,120) : '',
          login:row.traderLogin == null ? null : String(row.traderLogin).slice(0,30)}));
        if (merged.size > 32) throw new Error('preview_broker_account_metadata');
      }
    }
    const rows = Object.freeze([...merged.values()]);
    if (accountCache.size >= 256) accountCache.clear();
    accountCache.set(digest,{rows,until:now()+15000});
    return rows;
  }
  return {
    accounts,
    async exchange({code,redirectUri,scope}) {
      if (scope !== 'accounts') throw new Error('preview_broker_scope_rejected');
      const tokenUrl = new URL('https://openapi.ctrader.com/apps/token');
      for (const [key,value] of Object.entries({grant_type:'authorization_code',code,
        redirect_uri:redirectUri,client_id:clientId,client_secret:clientSecret}))
        tokenUrl.searchParams.set(key,value);
      const response = await fetcher(tokenUrl,{headers:{Accept:'application/json'},
        signal:AbortSignal.timeout(10000),redirect:'error',cache:'no-store'});
      if (!response.ok) throw new Error('preview_broker_exchange_failed');
      const data = await response.json();
      const access = data?.accessToken, seconds = Number(data?.expiresIn), until = now()+seconds*1000;
      if (data?.errorCode || typeof access !== 'string' || !access || access.length > 1536 ||
          /[\r\n\t ]/.test(access) || !Number.isSafeInteger(seconds) || seconds < 1 ||
          seconds > 90*86400 || !Number.isSafeInteger(until))
        throw new Error('preview_broker_exchange_failed');
      const rows = await accounts(access); // server attestation, not client param
      if (!rows.length || until <= now()) throw new Error('preview_broker_view_not_attested');
      return {access,until,scope:'accounts'}; // Never persist or return refreshToken.
    },
    symbols(entry,access) {
      return upstream.channel(entry.isLive).symbols(Number(entry.accountId),access);
    },
    candles(entry,access,symbol,period,from,to,count,options) {
      return upstream.channel(entry.isLive).history(Number(entry.accountId),access,symbol,period,from,to,count,options);
    },
  };
}
