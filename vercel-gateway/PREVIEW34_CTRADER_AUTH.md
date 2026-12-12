# Stage 34 cTrader authorization: independent activation gate

This source is deliberately **not mounted** by `api/index.mjs`; no gateway
environment, Android manifest, account session, signing asset, or live API was
changed. The local tests exercise the protocol only.

The current production browser flow is tied to `tradelab://` or
`tradelabflutter://`; the preview must not declare either. Its separate
candidate Android package is `com.tradelab.engineeringpreview34`. The helper
accepts only an explicitly enabled configuration with a different HTTPS
origin and cTrader client ID from production and a pinned exact signing
fingerprint. The eventual App Link should be statically restricted to exactly
the preview host and `/tradelab-preview34/ctrader-return` on Android 13; the
association serves only that package and certificate. An unverified link
should stay in the browser without redirecting to either legacy scheme.

The browser authorization URL requests cTrader scope `accounts` only.
Before exchanging a code, the module requires an exact round-trip of
unpredictable OAuth state bound to a protected browser-cookie envelope. The
handoff URL carries only a short-lived sealed ticket, in the fragment so it
is not transmitted to the HTTPS fallback server. An atomic replay ledger
and verifier/challenge check fence callback and redemption reuse. Separate
encryption domain and sealed schema bind credentials to the preview
audience. There is no refresh token in the ticket or resulting session; the
accounts-only access lease lasts at most one hour. The current production
code does not consume this preview token.

## Preconditions for any activation

1. Approve an isolated HTTPS origin, verified package + stable signer and
   genuinely independent cTrader application registration, dedicated keys
   and an exact allowlisted callback.
2. Validate **provider** state round-trip with a separately approved test
   account. The cTrader Open API documentation explains `scope=accounts`
   and registration of redirect URIs but does not document return of
   `state`. A missing state must fail, not silently fall back. Verify that
   the dedicated adapter can attest accounts-only upstream authorization;
   it must not infer authority from an unvalidated client parameter.
3. Supply a durable cross-instance atomic claim store with expiration and
   fail-closed errors. The Set in the tests is not a deployment option.
   Cookie should be `__Host-` scoped (Secure, HttpOnly, SameSite=Lax,
   root path on the isolated host, no Domain), and expired/deleted by the
   adapter. Reject repeated callback form/query fields; do not log state,
   authorization codes, tickets, broker or app bearer tokens. HTTPS-only
   landing page must emit no-store/no-referrer headers and no legacy scheme.
4. Confirm both installed production and preview apps on Android 13:
   verified link routes only to the exact preview certificate/package; a
   missing or different signer stays in the browser. Test expiry, replay,
   wrong verifier and app restart. Expose no order/trading endpoints and do
   not deploy or enable the feature without approval.

Primary references: [cTrader account authentication](https://help.ctrader.com/open-api/account-authentication/),
[cTrader application registration](https://help.ctrader.com/open-api/api-application/),
[Android verified App Links](https://developer.android.com/training/app-links/verify-applinks).
