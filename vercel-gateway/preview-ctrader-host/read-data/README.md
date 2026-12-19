# Demo read-only cTrader data core
Inert: no HTTP route, signing, APK, background credential renewal or real brokerage requests are enabled by importing these files. Mount only behind separate owner authentication, exact verified callback/state and durable one-use code admission. Supply a dedicated random AES key server-side; do not reuse Android signing or OAuth credentials. Only explicit SCOPE_VIEW and selected demo account qualify. Session handles are not intended for URLs or direct use from Android. Refresh operates on demand, and uncertain rotation requires a new grant rather than reusing a potentially spent refresh token.
History is a bounded UTC page adapter layered over the repository's cTrader transport, not a completeness claim. Empty pages and inferred gaps never create candles. Persist pages and continuation atomically in a separately qualified history job before opening user endpoints. No live-account or order operations exist here.
Verification: node --test read-lease.test.mjs uses synthetic fixtures only. Production Redis witness dpl_A42GE793TQZbxbN9KyBKJgKkSa3y exercised encrypted test storage, a single concurrent rotation, and a fresh reader, with no real account grant or activation.

## Phase 2: exact transport + durable journal
Owner-bound server service wires the Phase 1 vault to the existing demo gateway and SQLite WAL history. Store SQLite on a dedicated persistent volume (not writable serverless scratch). The caller owns authorization of the owner context and must not mount these functions on public endpoints. The signed owner binding is not an Android credential or URL parameter. Revocation is a durable CAS tombstone; cached history requires a currently active lease. A fresh provider test is needed before enabling real refresh.
The integration suite exercises the actual WebSocket protocol implementation with a synthetic peer and an actual SQLite file: exact enum, count-back cursor, truncated-empty retry, owner denial, revocation and re-open. It does not claim cTrader live data, mixed-source parity, or Android testing. Fixed-duration timeframes still use bounded UTC timestamps. D1/W1/MN1 require a trusted calendar source to supply a closed cutoff; missing cutoff rejects publication. Untyped gaps are not labeled market closures or filled. The journal yields monotonically ordered canonical [UTCms,open,high,low,close,volume] for future engine consumers.

## Phase 3: incremental history journal
A read-only history request extends a previously admitted overlapping range by queuing only its missing lower and/or upper intervals. Separate work windows use immutable cursors and serialize page/receipt/checkpoint updates in SQLite. Existing Phase 2 rows and checkpoints slide into the first work window without replaying previously stored pages. Broker-empty, truncated-empty, calendar-blocked and currently-unclosed ranges retain the cursor.
The gap index detects spacing anomalies between pages (not just inside one packet) and replaces a gap when real candles are inserted inside it. Each observed gap is queryable with reason `unclassified` until trusted broker calendars/holidays can distinguish expected closures. Never infer a closure from price inactivity.
Evidence: targeted Node suite passed 13 cases on real SQLite files, including a second process and SIGKILL during an uncommitted candle/checkpoint transaction. Protocol peer was synthetic; there was no real broker retrieval or refresh. A provider response after revocation did not commit in the tested single-process interleaving; do not claim distributed revocation is qualified. Running on a production SQLite volume still requires a dedicated persistent service: there is no candle DB in Vercel Functions and no public endpoint was activated.

## Phase 4: persisted work and revocation
Disjoint requests queue only their own intervals; overlap is subtracted against registered work windows. Empty, calendar-unknown, and not-yet-closed windows persist exponential backoff and stop for review after five attempts. Other eligible windows continue.
The owner service closes a SQLite lease fence before broker-store cleanup. History append checks that same fence **inside BEGIN IMMEDIATE**, not via an external last-minute check. A second process revoking after preflight but before commit is covered by a regression test. Production volume opening fails on Vercel, volatile/unmounted paths, or a mismatched deployment marker and requires a lease at commit. Actual provider restart qualification still needs a dedicated mounted volume.
A bounded owner quote read uses the existing read-only spot subscription. It rejects stale/invalid/mis-scoped ticks, normalizes Bid/Ask/Spread and detaches on completion or timeout. That is not a qualified continuous stream, reconnect/backfill strategy or production observation.

## Stage 36.2: private composition and hosted restart acceptance
The certificate-only Vercel route delegates to `createPreviewCTraderHandler({enabled:false})` in `../vercel/readonly.mjs`; the diagnostic readiness route delegates to the same handler. A successful App Links response does not activate this route. Do not toggle it or route public requests into the worker.

`openPrivateReadRuntime` composes verified volume admission, SQLite's lease fence, the encrypted DEMO market adapter, and owner checks. The caller must supply independently verified owner and callback admission, and the existing Redis atomic claim adapter for the separate `data_code` namespace. Do not create request-derived owner identities or skip state verification. No public route or actual callback has been wired by importing this composition.

Qualification image only, with no OAuth credentials, public port or trading code:
```sh
docker build -f preview-ctrader-host/read-data/Dockerfile.qualification -t tradelab-volume-proof .
# From vercel-gateway. Mount the SAME qualified volume at /mnt/history.
# Its private .tradelab-history-volume marker must already exist.
# Run the image on that mount with args 'write', then restart/recreate the instance
# and run it again with args 'verify'. Use the same randomly generated
# TL_HISTORY_RESTART_CHALLENGE (32–96 base64url characters) for both.
# TL_HISTORY_VOLUME=/mnt/history and TL_HISTORY_MARKER matching the mounted identity.
# The mount and marker must be readable/writable by the image user (UID 1000).
```
Keep the provider volume ID and both redacted result receipts. The test checks SQLite durability across distinct processes locally; it is not evidence for a hosted restart. A private persistent service, actual restart, owner gateway routing and broker authorization remain separate operational steps.

## Owner invitation and browser start (source-only)
When a hosting adapter supplies a verified operator authority, `composeOwnerDataBrowser` can issue and revoke a short-lived Redis invitation for the operator's exact DEMO account and native app proof. A mismatched proof must not consume the invitation; competing instances use an atomic compare-and-delete. The issue/revoke functions are server-only, not HTTP routes. Never derive the operator's identity or account from request input.

The composed browser start handler reads the invite and app challenge from the fragment client-side, clears the fragment, then POSTs them only to the pinned origin on explicit user action. It returns only a narrowly validated official accounts-scope consent destination and a bounded state cookie. Callback delivery and mobile redemption remain separate authorities. Local tests cover the composed flow across independent runtime instances using a Redis command double. No Vercel rewrite, protected real Redis qualification, owner invitation, broker session or device authorization is part of this change.

### Dedicated owner-data deployment candidate (not enabled)

From this gateway with lockfile-installed dependencies, run
`node scripts/package-owner-vercel.mjs /new/path/.vercel/output` (create the parent,
not `output`). This only builds a local Vercel Build Output API v3 directory. It
places each handler at its exact registered filesystem path, including the
existing certificate-only App Links response, without rewrites, internal route
selectors, legacy OAuth endpoints or a published operator interface. Candidate
entry points are limited to exact-host owner browser admission, callback,
return, session redemption, catalog, ticket issue and closed-candle pagination;
the legacy readiness path remains explicitly disabled and does not imply owner
data readiness. The HTTP deployment does not claim cTrader live quotes.

Do not stage with a command or API that could move the Production alias or copy
the existing Production-only broker/Redis credentials to Preview. This build
requires the exact owner-data activation flag, registered application/origin/
callback, existing verified leaf certificate and the existing project KV and
OAuth inputs. Runtime additionally rejects absent, malformed, duplicate or
zero 32-byte server key material for callback, mobile credential, encrypted
handoff and encrypted vault. Those are separate from Android signing; never
print or bundle their values. Merely generating the package cannot make an
invitation, access cTrader or touch Redis. After verifying deployment protection,
qualify Redis and the independently authenticated operator before any app
invitation. A generated deployment hostname is not a substitute for the
registered callback hostname; never spoof it to manufacture a passing result.

Local transport tests run the generated packages and check original path/query,
separate unchanged asset association, cookie/redirect propagation, fallback,
disabled mode and rejection of wrong hosts and unmounted routes. These tests
use fixtures, not the deployed Vercel/Redis environment or Samsung App Links.

The operator-only `node scripts/qualify-owner-redis.mjs` preflight is not included
in any deployed function. It requires the existing protected Production
execution environment to inject its KV REST settings, plus the per-execution
`PREVIEW_CTRADER_RUN_OWNER_REDIS_QA=true` opt-in. It exercises two independent
service instances and the real Redis commands with random, expiring fixture
identities. It makes zero broker requests. It checks one-use invitation,
callback and app handoff, wrong proofs, read-only receipt, cross-worker revocation,
and emits no session, credential, account, endpoint or secret. It does not
change the Production alias or certify Spotware/Android redirects.

Local verification: both preflight tests passed with an actual Redis 7.2.17
binary on loopback, including concurrent Lua compare/delete, encrypted vault
read and revocation; only the expired-by-TTL replay guard and revoked vault
record can remain. SHA-256 of the upstream source archive:
`07c679c013fd82513299733bddf91999bbbc830351ec9ea985a533b09a595d76`.
The loopback adapter is not the deployed Upstash HTTP service. The latter
remains unverified for this owner-data path.

Owner catalog clients may request exact `?taxonomy=1` to receive optional
`category` and `assetClass` labels. The original flat contract sends no extra
broker requests. The classified contract joins
[Spotware's symbol, category and asset-class models](https://help.ctrader.com/open-api/model-messages/)
via numeric IDs, using the
[read-only metadata requests](https://help.ctrader.com/open-api/messages/) for the
same verified DEMO account. Missing joins, conflicting IDs, wrong-account
messages and a bounded metadata deadline never invent classifications or hide
an otherwise valid code. The client preserves broker names and makes labels
searchable; it does not infer them from suffix, prefix, or assumed broker
coverage. Fixtures do not certify what this owner's broker actually offers.

The private operator module (`scripts/owner-operator.mjs`) is also outside the
Vercel package. It exposes no CLI or HTTP issuance route and does not return
or log the invitation. Its trusted host must pin the owner, exact DEMO account,
and release SHA in protected configuration, implement a fresh verifier for the
hosted Redis proof, protected staging, exact callback, Android App Links and
compatible signed build, and supply private delivery for the proven owner's
app challenge. Clients cannot choose the account or provide release evidence.
Unverified delivery attempts retire the invitation when possible; otherwise
its existing five-minute expiration remains in force. This is a tested
operator boundary, not proof that a live verifier or invitation exists.

A separate private retirement operation can invalidate the pinned DEMO app
session even when the callback deployment is unhealthy. It deletes the
matched authority indices atomically and retires the encrypted lease using
the existing store; it does not contact the broker or accept an account or
session ID from its caller. It creates no public sign-out route. Local
qualification races two operators on the same synthetic session, then proves
a second worker denies subsequent reads. This does not revoke provider-side
authorization or demonstrate any change to a real account.
