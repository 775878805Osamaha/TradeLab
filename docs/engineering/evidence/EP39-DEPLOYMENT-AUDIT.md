# Phase 06 · EP39 operational evidence · 2026-12-23

> Historical record. The live quote and reconnect rows below are superseded by the [approved build analysis](EP39-INSTALLATION-DECISION.md). The owner quote issuer was compiled off.

Base 9c9abd08. Fixed production dpl_Eu5KwNEei22QCnkdsU5PR8YMVmiM READY. Its downloaded vercel.json lists owner-check but no owner-connect readiness. Four functions owner, owner-callback, readiness and readonly. No middleware artifact. The 404 occurs at routing. No evidence of Redis failure. Previous Preview dpl_GR63NgzGJD9aeMKqj2pPhxkXKfSn uses one api/index function. Config SHA1 83a4ff859ee9de2dde194e44c90741f809a8da2c matches ep39-preview/vercel.json before this change. Its 503 matches the explicit disabled branch before admission or storage. Metadata disclosed no deployment Git SHA or project root override. Source uploads use root vercel.json, framework null. Runtime level queries returned empty groups. No historical environment value audit available.

New SSO-protected Preview dpl_er3D2crJCQfd24xzHC82BNK7A6iU READY, 33 source files using previous Preview path inventory, current checkout, ep39-preview index imports relocated one level. No production promotion. Host tradelab-ctrader-preview-rjy2ucqkd-775878805osamaha.vercel.app. GET /auth/ctrader/preview34/owner-connect/health via authenticated Vercel returned 200 routing ok, owner disabled, provider and storage unchecked. Anonymous 302. Readiness 503 disabled. GET options, verify and callback 503. Direct /api/index 404. Never promote the closed fixture. Production recovery requires separate approval for owner routes, verified callback, quote upgrade and server configuration.

## Custody and recovery

owner-runtime.mjs requires PREVIEW_CTRADER_OWNER_VAULT_KEY_B64 (original 32 bytes in Base64), distinct from CALLBACK, MOBILE and HANDOFF. No matching key name among 10 visible Production-only variables. KV connection names exist. No Preview bindings. read-lease.mjs uses tl-preview:demo-view-vault: plus opaque lease ID and tradelab.ctrader.demo.view.v1 associated data. No evidence of matching old records or key history. Never scan or print records. Require matching trusted old ID, original vault and deployment lineage before private inspectExistingSession. A valid access attestation leaves refresh unknown. Refresh rotates state. No writes or OAuth permitted.

Break the bootstrap dependency by deriving DEMO VIEW from an independent authenticated operator record or validated existing lease, without requiring a TradeLab passkey. Separately verify the operator and a fresh device-bound challenge for that specific installation. EP39 PKCE alone proves verifier possession, not physical device identity. No verified installation attestation channel located. Bind both proofs to one expiring browser session, check absence of prior enrollment, use fixed RP/UV then signed possession. Require separately verified replacement-device recovery and the registration-only rollback plan. No personal data in source.

## Client contract and acceptance

Source b80486f9 under flutter_app/lib/engineering_preview. All rows require S20 testing. No real account exercised.

| Feature | EP39 contract | Acceptance |
|---|---|---|
| Connect and browser | preview34_ctrader.dart connect, fixed discovery and launch | Verified host, single browser launch after admission |
| Callback and links | server callback, Android return and acceptReturn | Verify app link on device, consume once, reject replay |
| Exchange and account | four fields, one pinned Demo ID, empty broker | Verify scope and selected ID. Multiple account list needs Flutter release |
| Balance | market_api.dart CTraderAccount has no balance | New API and Flutter release, compare to provider |
| Symbols and history | owner catalog, loadChart and loadOwnerHistory | Switch instrument and frame, compare closed OHLC and timestamps |
| Live bid/ask | preview_ctrader_foreground.dart quotes path, chart quote strip | Missing /v1/owner-read/quotes upgrade mount. Require authenticated 101 and fresh ticks |
| Forming candles | preview34_live_candles.dart uses public Binance spot only | New Flutter release for cTrader OHLC updates, check bar boundary |
| Reconnect | three bounded quote retries in foreground | Drop network, confirm fresh subscription or exhausted retries |
| Persistence | pending return only, in-memory active token capped at one hour | New Flutter release for active process restart. Kill and reopen, verify or reject expired lease |
| Disconnect | revokeSelectedSession | Test only on separately approved disposable session, no existing grant deletion |
