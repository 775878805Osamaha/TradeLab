# EP39 • Private recovery and first enrollment

25 December 2026. P06-25, from c239f6f2 on integration/ai-quant-lab. Release stays blocked. No change to the current Production deployment, Redis grants, recovery keys, Android or OAuth. No real account data was used.

## Deployed evidence

| Area | Status | Observation |
|---|---|---|
| Preview storage | VERIFIED | dpl_FmQRyzHCUhtVdSMks2xhk867ZuMt ran 49 assertions. Two distinct restricted credentials, isolated test data, 16 explicit NOPERM replies across GET and SET outside each intended scope, including reciprocal probes. |
| Cross-deployment restoration | VERIFIED | dpl_2ymx7wsmvficKCv6Hk4WoHHVpuRy ran 15 assertions. Restored authenticated ciphertext under the current Preview key in another deployment. The short record had expired. Same encrypted bytes after readback. |
| Broker validation | NOT_TESTED | Account and scope replies in this proof are fixtures. The read path rejected a different account, Trade, Live, multiple accounts, simulated unavailability, a wrong encryption key and an expired access time. No provider calls or refresh attempts. |
| Final protected deployment | VERIFIED | dpl_AzDAZefBHDYRh9cDVkXbY2FQ5sYi returned health 200 with get_scope_verified, provider not_checked and ownerAccess disabled. Owner discovery 503 with the exact disabled five fields, quotes GET 426 with enabled false, private registration begin GET 404. |
| Rotation | PARTIALLY_VERIFIED | Current restricted access works. No proof of old credential rejection from current authentication. No old value recovered, replayed or rotated. |
| Fixed origin | BLOCKED | Production was left unchanged. See [previous routing inspection](EP39-BOOTSTRAP.md). No enrollment URL. |
| Operator, installation and existing grant | BLOCKED | Missing authenticated first-use inventory, independently verified phone binding, valid session reference, trusted control plane and independent runtime key configuration. |
| S20 passkey, app return, restart and disconnect | NOT_TESTED | Local signatures and Android source cannot establish phone behavior. |
| Real account, price stream and chart | BLOCKED | No provider session or live market acceptance. No real reconnect across 25 s, 300 s or network loss. |

[Sanitized check output](EP39-RESUME-CHECKS.json) records boolean observations only. Both ephemeral bundles rejected immediate repetition. Temporary diagnostics invoked scripts/preview-resume-proof.mjs only at the protected Preview health path, with a fixed phase, random run ID and deadline inserted during packaging. The deadline was 285 s from preparation. Neither caller input nor a client-provided origin is used. The final 37-file package excludes operator and proof scripts. No user key lookup, key scans or cleanup commands. Synthetic records use short TTLs and NX. ACL probes use fresh opaque keys, never existing application keys. The check totals include prerequisite guards.

## Changes and operational limits

- Registration uses one owner-wide slot across account, installation and browser changes. An independently verified inventory must include older installations. Absent rows do not prove first use. Pending authority is short-lived and its scope includes the browser digest. Permanent custody and retirement remain in the private control plane. No extra commands granted to either Preview identity.
- Redis GET and conditional SET are sufficient for disposable one-key stages. The private operator still needs multi-key atomic custody and a server clock. Splitting it into conditional writes could permit a partial enrollment. The private script has no public route.
- Qualified EP39 b80486f9 requests readiness **before** choosing its app verifier. Private resume mode can wait for that digest only after independent qualification. Before UV it requires an external receipt tied to the phone, owner, account, approval, browser, credential digest and epoch. Revalidation is required on the finishing request.
- The strict resume path accepts only the existing signed mobile credential, its two matching indices and the same unexpired Demo VIEW lease. A single CAS reserves the approval. Ambiguity blocks a retry and never revokes the incumbent. The browser accepts only the exact fixed App Link with one verifier-bound data ticket. No grant, callback, data-start, or automatic fallback to approved_new_once.
- The installed app has no API for signing a fresh, server-issued installation nonce. It also does not retain the owner-read mobile token across restart. A repository signer pin, a screenshot, successful App Links association or a prior provider grant cannot supply those missing proofs. For equivalent assurance obtain independent installation evidence or add a separately approved client implementation for nonce-bound installation proof and protected session recovery. No APK was built.
- Account balances, durable reconnect and historical chart behavior remain limited to the installed client capabilities in the [deployment audit](EP39-DEPLOYMENT-AUDIT.md). Trial access must remain accounts-only, one Demo account. No new OAuth approval.

## Next decision

Verify that a trusted operator can supply an external installation receipt, a private reference to an existing signed mobile session and a single verified Demo VIEW lease. Stop on unknown inventory. If the required device evidence is unavailable, request separate approval for client work before any build. Publish no registration link until the fixed domain and all previous conditions are met.

## Access expiry and route checkpoint

[63891482](https://github.com/775878805Osamaha/TradeLab/commit/63891482a88acbefa4ed8c3ce433e2bc7e2651ce) confirmed [owner readiness 404 and quote GET 404](https://github.com/775878805Osamaha/TradeLab/actions/runs/51827380544/job/160228037270) on the fixed origin. Legacy readiness 200, disabled accounts. Asset Links had the exact package, SHA-256 and relation. The domain still targets dpl_EDsmmnud2tK1NpRhXPNuSDchU7h3. No public route changed.

- [CI](https://github.com/775878805Osamaha/TradeLab/actions/runs/51827380538/job/160228037504) confirmed SSO on ten Preview deployments, 238 gateway tests without skips and a 25018 ms simulated reconnect followed by denial on retirement. [Chromium](https://github.com/775878805Osamaha/TradeLab/actions/runs/51827380549/job/160228037142) confirmed five virtual cases plus normal and lost-reply enrollment. [Quant](https://github.com/775878805Osamaha/TradeLab/actions/runs/51827388882/job/160228064533) had 50 skips among the main 2142 tests. These are separate from Preview and phone evidence.
- The new private existing-access policy propagates from the candidate into the broker adapter and lease vault. It refuses code exchange, new admission and automatic refresh before any reservation. Eligibility stops at the earlier of lease expiry or 60 seconds before provider access expiry.
- dpl_HzV2wQbDkQAHX82t41Pz6nEgS39F ran a separate 125-second-window protected diagnostic. All ten checks passed, including actual Redis reads before and during the margin, denial to two competing readers and unchanged ciphertext with no callback to refresh. All three temporary diagnostic deployments rejected both immediate reuse and post-deadline execution. Their return bodies are recorded as booleans. No session data was exported.
- dpl_4HUyskK3yWKbmqygosxSHe3AW1aE supersedes the earlier closed Preview. All 37 source UIDs match the uploaded tree using Vercel file SHA-1 after relocating the Preview-relative imports. The two outputs are api/index and api/quotes. Health returned get_scope_verified. Discovery stayed 503 disabled, quotes 426 disabled and private-registration begin GET 404. Production credentials were not inspected or changed. A same-named REDIS_TOKEN entry remains in Production metadata. Its value, identity and historical revocation are unknown.
- The offline browser fixture uses the actual page and CSP with a virtual authenticator. Origin, top frame, exact destination and Fetch type are checked. Playwright's interception precedes final Fetch Metadata, so the test supplies the same-origin metadata if omitted. Device, broker and operator evidence are synthetic. No claim of installed-app receipt, hardware attestation or actual market activity.

All six push runs and five pull-request runs at 63891482 finished successfully, including the [Flutter range and Replay suite](https://github.com/775878805Osamaha/TradeLab/actions/runs/51827388867). A completed workflow does not turn skipped cases into passes. Local follow-up after the access guard ran 240 Node cases with 233 passes and seven Redis-dependent skips.

## Browser observation correction

[418cf37f](https://github.com/775878805Osamaha/TradeLab/commit/418cf37f3a1b2a6a40f1041542017a3fcee1916f) ran 240 [gateway tests](https://github.com/775878805Osamaha/TradeLab/actions/runs/51829368687/job/160234381939) on real isolated Redis, with no skips or failures. Vercel SSO returned 302 on twelve hosts. Synthetic reconnect 25011 ms then 1008. The first [integrated browser run](https://github.com/775878805Osamaha/TradeLab/actions/runs/51829368826/job/160234381621) failed because Chromium blocked Playwright's predicate string under the page CSP. The correction observes navigation without relaxing security policy. The local browser completed the negative page check but crashed in its virtual authenticator flow. Rely on the pinned CI browser for an actual result.
