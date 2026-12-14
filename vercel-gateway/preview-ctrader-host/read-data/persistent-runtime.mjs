// Server-only composition. No listener, public routes or live-account channel.
import {createHash} from 'node:crypto';
import {createReadOnlyCTraderData} from './broker-data.mjs';
import {createOwnerHistoryService} from './owner-history-service.mjs';
import {openVerifiedHistoryVolume} from './durable-volume.mjs';

export function openPrivateReadRuntime({
  root, expectedMarker, bindingKey, authorizeOwner, authorizeCallback, claimOnce,
  marketOptions, openVolume = openVerifiedHistoryVolume,
}) {
  if (typeof authorizeOwner !== 'function' || typeof authorizeCallback !== 'function' ||
      typeof claimOnce !== 'function') throw Error('private_admission_required');
  const journal = openVolume(root, {expectedMarker});
  try {
    const market = createReadOnlyCTraderData(marketOptions);
    const service = createOwnerHistoryService({authorizeOwner, bindingKey, market, journal});
    const {bindAfterExchange, ...ownerOperations} = service;
    return {
      ...ownerOperations,
      async admitOwner(context, callback) {
        const owner = await authorizeOwner(context);
        if (typeof owner !== 'string' || !/^[A-Za-z0-9_-]{1,100}$/.test(owner)) {
          throw Error('owner_required');
        }
        // Trusted callback verifier must authenticate exact state + this owner.
        // The runtime is never callable directly from arbitrary HTTP input.
        const grant = await authorizeCallback(context, callback);
        const {code, redirectUri, scope, expires, accountId} = grant ?? {};
        const remaining = expires - Date.now();
        if (grant?.owner !== owner || scope !== 'accounts' || !Number.isSafeInteger(expires) ||
            remaining <= 0 || remaining > 600000 || typeof code !== 'string' ||
            !/^[!-~]{1,2048}$/.test(code) || redirectUri !==
            'https://tradelab-ctrader-preview-ro.vercel.app/auth/ctrader/preview34/callback' ||
            !Number.isSafeInteger(accountId) || accountId < 1) throw Error('callback_rejected');
        const digest = createHash('sha256').update(code).digest('base64url');
        if (await claimOnce('tradelab.integratedpreview.ctrader.data_code', digest, expires) !== true)
          throw Error('code_already_claimed');
        const lease = await market.exchangeAdmittedCode({code, redirectUri, scope,
                                                        accountId:String(accountId)});
        try {
          if (await authorizeOwner(context) !== owner) throw Error('owner_required');
          return await bindAfterExchange(context, lease, accountId);
        } catch (e) {
          await market.revokeSession(lease.sessionId);
          throw e;
        }
      },
      close() { journal.close(); },
    };
  } catch (e) {
    journal.close();
    throw e;
  }
}
