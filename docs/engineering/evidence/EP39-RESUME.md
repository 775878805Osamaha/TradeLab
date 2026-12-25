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
