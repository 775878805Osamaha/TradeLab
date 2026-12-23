# P06-25 · Registration-only release gate · 2026-12-23

The owner permits production changes on the fixed origin only for protected first registration, after independent verification of the owner, installation, DEMO account and security checks. No authorization to enable broker access, OAuth, trading, new hosting, APK builds or identity replacement. Keep existing routes and user data intact.

## Baseline and blockers

- Build run 51364920687 uses the fixed origin https://tradelab-ctrader-preview-ro.vercel.app and both owner flags. Source b80486f9 checks verified App Links before discovery. Public Asset Links returned 200 with the EP39 package and previous signing fingerprint. The phone's actual verified state is unobserved.
- Direct HTTPS GET on the fixed host returned 404 for /auth/ctrader/preview34/owner-connect/readiness and 200 with enabled false on /auth/ctrader/preview34/readiness. Vercel authenticated fetch gave the same owner 404 but differed for the legacy and Asset Links URLs (400/404). Recheck direct public probes before deployment. Protected Preview dpl_GR63NgzGJD9aeMKqj2pPhxkXKfSn returned 503 disabled. Never promote this closed fixture.
- Vercel production alias observed on READY dpl_Eu5KwNEei22QCnkdsU5PR8YMVmiM. Project variable names inspected without decryption. No Preview Redis or provider configuration observed. The owner enable flag, registered origin, callback, ID and four owner key names required by owner-runtime were absent. Keep these disabled. No evidence of registered provider redirect or hosted session.
- Expected callback /auth/ctrader/preview34/callback and Android return /tradelab-preview34/ctrader-return are different. Only accounts, DEMO and SCOPE_VIEW may qualify. No real exchange, refresh, quotes, balance, candle, reconnection or revocation was attempted. Pending-return storage does not establish persistent active sessions. No balance rendering contract found in inspected EP39 cTrader client.
- Never use the EP39 receiver, signing identity, chat consent, app screenshot, browser claims or an unverified account number as registration authority. No independent current phone/session and DEMO binding was available. The test process supplies synthetic admission only.

## Before any release

1. Verify the existing private operator's identity independently. Use an authenticated private source of the previously approved DEMO VIEW binding and a fresh installation-bound proof from the target phone. Establish a single browser session linked to that proof. If unavailable, keep registration closed. No owner records in Git or chat.
2. Verify current release, deployment alias, App Links and absence of previous enrollment. Pin the session and an expiring authority in the private control plane. A protected browser session must be verified afresh for each step. Do not trust request flags. Redis-backed custody and the registrar must share the same installation. No general-purpose operator endpoint.
3. Review the exact production artifact and preserve legacy behavior. Integrate the private adapter with authenticated admission, a private browser UI and bounded request transport. Test isolated artifact, no logs of credentials, challenge expiry, duplicate rejection, unauthorized access, retirement, replacement-device recovery and rollback on protected staging with synthetic data. Test the same fixed RP at the appropriate trusted origin. A preview hostname cannot enroll this production credential.
4. Only after these checks, publish registration alone. Verify owner discovery remains closed and no broker route, token exchange or WebSocket is activated. On S20 Chrome confirm fixed hostname and system UV twice, then verify a fresh signed challenge without OAuth. A successful browser prompt alone is insufficient.

## Rollback before and after registration

Re-read alias immediately before change. Stop on drift. Preserve the previous deployment and route inventory. On unexpected exposure, changed legacy response, signing mismatch, registration failure or data regression, close admission first, invalidate private session and pending authority, restore the previously verified deployment alias in this project, then recheck public paths, package, fingerprint and OAuth-disabled state. Never delete enrollment records, overwrite a credential, clear phone data or roll back Redis. A suspected compromise requires separately controlled retirement and review of mobile and broker sessions. Retirement is permanent for that installation. Lost-device reenrollment on a different phone remains unqualified.

## Reproduce isolated integration

Run npm ci --ignore-scripts in vercel-gateway. From its scripts/private-registration directory run python offline_roundtrip.py with Playwright, TRADELAB_REDIS_FIXTURE_BINARY set to an isolated redis-server with adjacent redis-cli and optionally TRADELAB_TEST_CHROMIUM set to a local Chromium executable. The test uses an offline virtual authenticator and disposable loopback Redis. It never contacts the production domain. The separate test_browser.py suite uses a simulated registrar. The runtime proof test does not authorize any account.
