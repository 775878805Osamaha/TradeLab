# EP39 first enrollment · 2026-12-25

Branch integration/ai-quant-lab, starting at 8354c431. P06-25 stays blocked before OAuth.

## Observations

| Evidence | Classification | Boundary |
|---|---|---|
| [Fixed origin observation](https://github.com/775878805Osamaha/TradeLab/actions/runs/51395262951/job/160146642400) | VERIFIED | Owner discovery 404. Legacy discovery 200 with enabled false and accounts. Asset Links package, relation and certificate matched. Android domain state on S20 untested. |
| Production dpl_EDsmmnud2tK1NpRhXPNuSDchU7h3 | VERIFIED | Downloaded source vercel.json has 10 rewrites, including owner-check and legacy readiness, missing owner-connect/readiness and owner-read quotes. No change. |
| Protected dpl_92TDjbSh345Bc4njbEeDj5JV7u8r | VERIFIED | Synthetic random keys on existing Free Redis. Separate identity and vault credentials. No existing keys inspected. Output reduced to checks below. |
| Protected dpl_HLVyja5ScnnMdfNsh2cs5LPQ8UZ1 | VERIFIED | Health 200 with storage get_scope_verified and provider not_checked. Discovery 503 with all five fields and enabled false. Quotes 426 with enabled false. Private registration begin GET 404. No test function in closed source. |
| Operator, owner-wide first-use inventory, installation, existing Demo VIEW grant | BLOCKED | No independent current receipts or recoverable authorized session handle. Grant inventory remains unknown. Do not refresh or authorize. |
| WebAuthn on S20, recovery and actual Android return | NOT_TESTED | An offline Chromium virtual authenticator is independent of S20. Fixed Origin and RP ID are required. |
| Account, symbols, snapshot, historical candles, chart and disconnect | BLOCKED | No broker session. No live evidence. |
| Live quote upgrade, market events, reconnect after 25/300 seconds or network loss | NOT_TESTED | GET 426 only describes the disabled preview transport. No authenticated 101 or provider events. |

## Hosted run

The proof build contained only the closed gateway and disposable identity QA modules. It did not include the private registrar. Only the pre-readiness challenge primitive and identity stages ran against hosted Redis. Each credential was denied GET and SET NX EX against random test suffixes in the other namespace, two legacy namespaces and an unrelated namespace. No privileged or destructive operations. This samples the ACL boundaries and does not establish global revocation of previously exposed Redis credentials.

An immediate second invocation returned complete false and once false. A one-shot marker covers the entire allowed launch window. The lost acknowledgement was injected after a real conditional write. Bootstrap expiry is an application deadline. The separate stage marker KEEPTTL check read null after expiry.

```json
{
  "complete": true,
  "checks": {
    "window": true,
    "once": true,
    "withinWindow": true,
    "identity0GET": true,
    "identity0SET": true,
    "identity1GET": true,
    "identity1SET": true,
    "identity2GET": true,
    "identity2SET": true,
    "identity3GET": true,
    "identity3SET": true,
    "vault0GET": true,
    "vault0SET": true,
    "vault1GET": true,
    "vault1SET": true,
    "vault2GET": true,
    "vault2SET": true,
    "vault3GET": true,
    "vault3SET": true,
    "bootstrapOnce": true,
    "bootstrapBrowser": true,
    "bootstrapInstall": true,
    "bootstrapEpoch": true,
    "bootstrapDeadline": true,
    "bootstrapRace": true,
    "bootstrapReplay": true,
    "bootstrapShort": true,
    "create": true,
    "duplicate": true,
    "browser": true,
    "phone": true,
    "race": true,
    "replay": true,
    "prepareLoss": true,
    "lostAck": true,
    "short": true,
    "marker": true,
    "keepTTL": true,
    "bootstrapExpired": true,
    "onTime": true
  }
}
```

## Authority and atomicity

- The bootstrap ticket is bound by digest to a browser, installation and private authorization epoch. A separate verifier must check the fresh nonce, release, version, package, signer and verifier digest on that installation. An App Link or browser assertion alone cannot establish this.
- An authenticated private operator must hold an exclusive owner-wide first-use reservation through atomic installation. The private host has to supply this inventory and an independently verified installation. No hosted implementation is presumed. The bootstrap handler needs an existing server-side lease, does not refresh, and accepts exactly one current DEMO account and explicit view-only permission. Unknown or revoked state fails closed.
- SET NX PX creates a disposable record. SET IFEQ KEEPTTL compares the exact serialized value and writes a spent marker. A dropped acknowledgement cannot justify retrying enrollment. Signed proof and final custody share the earliest observed deadline. Inspect authoritative state privately after ambiguous installation. Never replace an existing registration or assume a new installation has no previous owner credential.
- Keep the atomic multi-key custody, retirement and handoff operations and their Redis time checks. GET with a separate SET cannot safely replace EVAL, TIME, EXISTS, DEL or PSETEX across these records. Neither Preview ACL has been expanded. No production restoration or migration.
- See [client capabilities](EP39-DEPLOYMENT-AUDIT.md) and [conditional registration and rollback](EP39-ENROLLMENT-ONLY.md). The device checks its App Link and then owner readiness before producing a verifier. The private challenge solves ordering only. Do not synthesize enabled=true, reuse an APK delivery key, or substitute a Preview domain for the fixed RP.

## Next

Verify an independent, nonce-bound S20 installation receipt, authenticated owner-wide custody reservation and the pinned existing DEMO VIEW lease via private operator channels. EP39 has no pre-readiness installation proof API. Without an independent route, a future approved app change is required. No new OAuth, fixed-origin release, recovery replacement or APK is authorized by this result.

## Ambiguous acknowledgment and foreground limits

P06-25 · A lost installation response remains unconfirmed in the browser. Private custody can read back the exact proof handle digest, authority epoch and original committed record in one snapshot. This is diagnosis only. No new route or Redis privilege.

e29f50e2 [gateway](https://github.com/775878805Osamaha/TradeLab/actions/runs/51802909491) passed 227 tests with zero skips and SSO on seven hosts. [Browser](https://github.com/775878805Osamaha/TradeLab/actions/runs/51802909391) passed five cases and a virtual roundtrip. The hosted proof later refused execution after expiry. Local follow-up passed 223, skipped 5. Loopback default close at 25023 ms, one fresh synthetic frame after reconnect, then 1008 on revocation.

- A SHA-256 receipt is bound to the original private proof handle, enrollment body and canonical operator authority. Only the authenticated private operator can inspect the matching revision-one result. The browser still sees an unconfirmed outcome on transport loss. An old receipt cannot resurrect a retired key. Missing or ambiguous evidence never implies no prior enrollment. No raw handle or receipt is returned by the diagnostic.
- Reproduction uses an offline virtual authenticator with loopback Redis, first with an ordinary response, then with a dropped response after the atomic install. Each ceremony uses a different synthetic installation. A fresh assertion must verify and permanent retirement must still fence reuse.
- EP39 source b80486f9, preview34_chart_screen.dart and preview_ctrader_foreground.dart. The initial 45-second ticket plus three renewals 5 seconds before expiry give approximately 165 seconds of continuous coverage under ideal conditions. With 60-second tickets that would be 225 seconds. These estimates omit client request latency. Three socket retries use 0.5, 1 and 2 seconds. A code 1008 ends retries. Vercel function duration alone does not renew application tickets. The 300-second requirement cannot be inferred from an upgrade.
- Run node scripts/ep39-foreground-window.mjs from vercel-gateway for a 25-second local WebSocket with no provider credentials. The test uses the actual server and ticket ports on 127.0.0.1 with a synthetic source. It does not exercise the Android client or prove market access.

## CI at 0f080557

[Verified source](https://github.com/775878805Osamaha/TradeLab/commit/0f0805570a9b2e9028b4e62e7e10a1508134efb8). All ten observed workflows reached success. No APK was requested. Earlier superseded range and Quant runs at e29f50e2 were cancelled and are excluded.

| Workflow | Result |
|---|---|
| [Offline EP39 passkey browser tests](https://github.com/775878805Osamaha/TradeLab/actions/runs/51803536348) | success |
| [Verify Phase 05 EP38 journeys (no APK)](https://github.com/775878805Osamaha/TradeLab/actions/runs/51803536271) | success |
| [EP39 protected routing tests](https://github.com/775878805Osamaha/TradeLab/actions/runs/51803536265) | success |
| [Verify Phase 05C product routes (no APK)](https://github.com/775878805Osamaha/TradeLab/actions/runs/51803536257) | success |
| [Verify Phase 05B product routes (no APK)](https://github.com/775878805Osamaha/TradeLab/actions/runs/51803536409) | success |
| [Verify TradeLab Android Quant native payload (no APK)](https://github.com/775878805Osamaha/TradeLab/actions/runs/51803541872) | success |
| [Quant Lab Python tests (no APK)](https://github.com/775878805Osamaha/TradeLab/actions/runs/51803541841) | success |
| [Verify cTrader gateway for Flutter](https://github.com/775878805Osamaha/TradeLab/actions/runs/51803541878) | success |
| [TradeLab chart rendered evidence](https://github.com/775878805Osamaha/TradeLab/actions/runs/51803541844) | success |
| [Verify TradeLab Flutter Range History](https://github.com/775878805Osamaha/TradeLab/actions/runs/51803542038) | success |

- [Gateway job](https://github.com/775878805Osamaha/TradeLab/actions/runs/51803536265/job/160152053846) had 228 passed, 0 failed, 0 skipped after Redis setup. Its 12 targeted route tests overlap the full suite. All seven SSO checks redirected to the provider. Local and lighter CI variants had 223 passed and 5 skipped. Do not add these totals.
- [Browser job](https://github.com/775878805Osamaha/TradeLab/actions/runs/51803536348/job/160152054064) passed five UI checks and two virtual browser scenarios including permanent retirement and lost acknowledgement after Redis commit. This is offline Chromium and local Redis.
- Timed loopback on CI closed after 25012 ms with code 1012 and reconnected. Synthetic revocation closed the next socket with code 1008. The Flutter owner entry check passed on Linux. The Quant unit group reported 2142 including 50 skipped. Skips are excluded from passes.
- Closed Preview manifest matched 37 of 37 source identifiers after import relocation. The temporary proof matched 39 of 40, with the sole expected difference being the time-limited health adapter. Follow-up refused execution after expiry. Production remains dpl_EDsmmnud2tK1NpRhXPNuSDchU7h3. No production credential was read, moved or replaced.
- Read-only reference review compared EP38 owner branch c60de86b and EP39 build bc943af7. EP39 workflow checks out b80486f9 and sets owner data and self-service. No Flutter diff between these EP39 sources. No merge or rebuild.
- Verified project variable names without decrypting. The dedicated identity credential is Preview-only. A same-named vault transport variable remains in Production. No inference about its value or status. No general Marketplace token in Preview. The original production CALLBACK, MOBILE, HANDOFF and VAULT owner key names were not present. Preview B backup 02 and keys unchanged.
