# DECISIONS

## 2026-12-23 · P06-25 · Depth reconnect observation boundaries

7cebc7a6 reports elapsed observation gap across two qualified windows. Overlap, empty samples or a nonadvancing sequence cannot qualify the reconnect. Local synthetic Python tests 11/11. No live claim. Isolated from EP39 cTrader.

Test sustained venue reconnect independently. P06-25 remains on integration/ai-quant-lab.

### Prior checkpoint


## 2026-12-23 · P06-29 · Require a fresh closing quote

09e87ae1 checks final quote sequence and elapsed time since the last published frame before qualifying a window. Reproduced two failures before change. Synthetic Python tests 10/10 with warnings treated as errors. Covered clock rollback, 3999/4000 ms boundary, expired quote and unsampled update. No live or Android performance claim. Outside EP39.

[Evidence](https://github.com/775878805Osamaha/TradeLab/commit/09e87ae180b700cea76cd7e4f5c42a0f4318e761)

Verify sustained public feed reconnect separately. EP39 protected run 51364920687 remains on integration/ai-quant-lab.

### Historical checkpoints


## 2026-12-23 · P06-29 · Detect depth reader exit while queue is idle

cefb948250f5ee9aab7acd42fe8a7022cf5493fa races reader termination against queue receipt. Reader error or EOF wins over queued data. Timeout and cancellation release the pending consumer. Local Python synthetic suite with warnings as errors passed 8/8. No venue, phone or CI claim. Outside EP39.

[Evidence](https://github.com/775878805Osamaha/TradeLab/commit/cefb948250f5ee9aab7acd42fe8a7022cf5493fa)

Review sustained venue reconnect separately. Protected EP39 replacement 51364920687 tracked on integration/ai-quant-lab.

### Historical checkpoints


## 2026-12-23 · P06-29 · Reject depth batches after reader termination

f894e6ab reproduced two false qualifications on the final queued message (EOF and malformed JSON). Recheck reader completion after queue wait. Local synthetic tests 6/6 after fix, previously 2 failed. Both scripts and spot_feed.py matched GitHub bytes. No push CI run observed for this scripts-only commit. No live venue or phone claim. EP39 source unchanged.

[Evidence](https://github.com/775878805Osamaha/TradeLab/commit/f894e6ab4ceb8a489f1e6b92a38f6c2262ea76c2)

Test sustained reconnection separately. Release job 158101575594 remains on integration/ai-quant-lab.

### Historical checkpoints


## 2026-12-23 · P06-29 · Exact price heatmap indexing

088039dc passed 18 Flutter and 4 Python cases in job 158102963277. Index each side per visible column, retain 24 samples and skip missing prices. Added a large BigInt price, side change, clipped peak and input mutation test. Removed per-cell Builder and linear scans. No device timing claim. Outside EP39.

[Actions](https://github.com/775878805Osamaha/TradeLab/actions/runs/51189021134) · 088039dc2dfff5f29760e1e71598d366d842903f

Check sustained reconnection and frame timing on device. Track protected EP39 only on integration/ai-quant-lab, run 51188614118.

### Historical checkpoints


## P06-29 · Depth imbalance · 90a54807

Quantity imbalance uses up to 20 levels per side and drops on disconnect. No new permissions or phone benchmark. Keep isolated from EP39. Check sustained live venue reconnection separately. Integration release decisions remain on integration/ai-quant-lab.

### Earlier branch notes

## P06-29 · Resume sequence protection · aa2ccfdd

The recent ID cache is bounded to 20 inactive markets. No stored depth snapshots or new app permissions. Keep this branch separate from EP39. Continue venue reconnect and manual refusal checks. Refer to integration/ai-quant-lab for release decisions.

### Earlier branch notes

## P06-29 · Symbol lifecycle · c4e93dca

Isolated depth changes only. No live connections or release input changes. See TEST-RESULTS.md. Keep isolated from EP39. Check mobile resume with a revoked market and preserved manual refusal. Live venue qualification remains open. Release state belongs to integration/ai-quant-lab, request 51161459818.

### Earlier branch notes

## P06-29 · Isolated transport diagnostic · 711c2930

Any transport exception invalidates qualification.

## P06-27 · [Offline recipient review](evidence/recipient-v2/OFFLINE.md) · dc968257

Separate the reviewed download from offline entry. Trust the local runtime only on an uncompromised device.

## P06-27 · Termux enrollment approved for testing only

Wait for public certificate only. Return its SHA-256 for owner comparison. Then issue an independent one-time encrypted challenge, authenticate the receipt separately, verify the proof and bind private handoff. No private key or passphrase in chat. Keep b80486f9 unchanged.

## 2026-12-22 · P06-27 · recipient transition

Storage CLOSED · Private licenses CLOSED · Delivery OWNER_ACTION_REQUIRED · Final source BLOCKED. Request route approval only. Then verify fresh public pin and one-time challenge on owner phone. Bind actual private transport before requesting separate build approval.



## 2026-12-22 · P06-27 · b80486f9 · current

Close only critical prebuild storage and private license scopes. No package until protected comparison, recipient proof and owner authorization.


## 2026-12-22 · P06-27 · Serialize watchlist ownership and close pinned-report read recovery · prior 656f0d28

Storage BLOCKED · Licenses BLOCKED · Signing OWNER_ACTION_REQUIRED · Source BLOCKED


## 2026-12-22 · P06-27 · Bind 144 private distribution decisions and complete the embedded Expat notices · prior c2431573

Storage BLOCKED · Licenses BLOCKED · Signing OWNER_ACTION_REQUIRED · Source BLOCKED


## 2026-12-22 · P06-27 · Gate a one-time protected public certificate comparison without a build · prior 379d9e86

Storage BLOCKED · Licenses BLOCKED · Signing OWNER_ACTION_REQUIRED · Source BLOCKED


## 2026-12-22 · P06-27 · Protect risk, forward and chart history from stale or unreadable records · prior 88e6c663

Storage BLOCKED · Licenses BLOCKED · Signing OWNER_ACTION_REQUIRED · Source BLOCKED


Keep deterministic research and paper only. Preserve distinct Pine price improvement and Nautilus limit recording. No engine behavior changes to match results.


## 2026-12-21 · Phase 06

P06-17 · Require a live confirmation epoch through the transaction. A quote before position opening cannot authorize a reduction. Return the persisted result for an existing operation. Keep offline ledger reads independent of quote refresh.


## Phase 06 · 2026-12-21 · Recovery checks

Treat mark time before entry as unavailable for valuation and unsafe for stop changes or exits. Keep recorded protection and fees visible without estimating missing quotes. Store the v3 test fixture in test/fixtures only. No production data in it.


## 2026-12-21 · 67cc9276 and next batch

Use the current causal tape address and its admission count. Inspect one selected interval, without a new quote API, duplicated trade viewer or reconstructed trades. Verify both directional totals with integer base quantities.


## Phase 06 · 2026-12-21

Latest requested close wins on a shared driver only after retirement. Replaced drivers have independent lifetimes. Never resume an interrupted manual seek automatically. Replay answers remain transient. Preserve existing secure history keys for non-Replay sessions.


## Phase 06 · 2026-12-21

Commit one height after gesture completion. Serialize writes and reject late restores after local changes. Scroll lazy lists until controls exist, retain hit tests and numeric checks.


## Phase 06 · 2026-12-21

A backward drag reduces the visible candle window immediately. Forward preview cannot grant access beyond the requested cursor. Issue worker seek on release only.


## Phase 06 · 2026-12-21

Use a separate widget test file to contain global capture font aliases. Keep fixture generation shared with the chart journey. A passing touch test alone does not qualify screenshot typography.


## Phase 06 · 2026-12-21

Reuse the Desk saved-job decoder, source hash, CPython read and debate UI. Assistant may open an existing completed session, never start a job or enable model access. Use generated unsigned host for profile dependency resolution only.

## Phase 06 · 2026-12-21 · P06-27 / P06-26 / P06-29 / P06-08

Keep original Flutter test manifest. Generate only the isolated product graph without dev_dependencies, never filter Gradle output. Treat profile, APK and handset as separate evidence. Keep live publication and historical read cutoffs identical for quotes and depth.

## 3078181d · 2026-12-21

Protect current quotes with the same time barrier as depth. Out-of-window reads do not retire a live generation. Removing a study retires selection and hidden state, preserving unrelated active styles. Treat profile advisory clearance and development/test tool exposure independently.

## P06-26/27 · profile source

Propose Flutter build 590001 plus existing ARM64 offset 2000 = 592001. No installed version assumption. Require package acceptance only after explicit build approval.

## 55e067d5 · graph verified and product integration pending

Use full top-20 replacements with increasing lastUpdateId. Partial stream IDs can jump. Keep incremental sequence rules in the existing separate feed. Never interpolate missing liquidity or attach live depth to Replay. Shared mint evidence is required to join two reports and cannot authorize execution.

## 884ff862 · investigation and correction

Require explicit review on any runtime archive drift including project module changes.

## b94a48ad · product verified, binary inventory submitted

Pin both whole archive hashes in addition to extension, library and module receipts. Keep the 4-second depth silence boundary and reset history after disconnect. A higher partial snapshot ID replaces the entire book. No retroactive fill, extrapolation or live Replay overlay. Treat unavailable risk evidence as insufficient.

## P06-27 · separate resolution and signing inspection

All unsigned Gradle work precedes the signing configuration inspection. Never supply secrets or dummy signing values to PR verification.

## P06-27 · external artifact identity

[02842445](https://github.com/775878805Osamaha/TradeLab/actions/runs/50846726374) ARM64 passed. External inventory rejected an unknown or repeated coordinate. Record each reference and require identical file paths on repetition. Reject unknown coordinates and conflicting files. No APK or signing. Diagnosis pending CI.

## 5d10ac38 · verified external files

Pin the entire externally resolved file receipt across runs in addition to comparing online and offline results in one run. Reject unexplained hash drift. Separate same-path references from conflicting files. Preserve explicit metadata-only records.

## 053b2566 · distribution follow-up

Use two 20-second windows to detect multiple four-second stalls, requiring at least 10 seconds of observations in each. A completed diagnostic is not a live qualification.

## e357e929 · source evidence and private rehearsal

Keep the private workflow limited to inert rehearsal. Use one canonical basename. Final delivery requires verified decrypted APK on an authorized workstation. Signed history import adds an owner digest to the neutral archive. Compare both identities separately.

## 602932ee · owner binding and disclosure

Keep authorization disabled. Require exact public import identity in both rehearsal and future package. Reject fresh reports after chart correction even if candle close time did not change.

## P06-27 and P06-29 · isolated candidate and public depth

Keep the 1.24.0 Tink experiment in a disposable Gradle project. Compare all 48 files, 52 coordinates and six projects against the scoped delta. Never use the candidate report for release signing.

## EP39 · third-party terms and freshness

Keep Kotlin-derived UnsignedLongs attribution separate from Guava dependency selection. Keep isolated Tink 1.24.0 out of the approved product even though all expected graph and file checks passed.

## 7ada313d · source verification

Accept 7ada313d as a source checkpoint only. Keep the private build inactive.

## P06-27 · storage isolation and chart evidence

Do not override external protobuf alone or alter storage to bypass the alert. Preserve production dependency and signing settings while distribution remains on hold.

## P06-27 · version fields and distribution evidence

Keep the replacement and the failure guard outside product storage. Retain original recovery paths and require Android checks. No signing permission changes.

## d0037628 · source qualification

Record d0037628 as source-qualified only. Keep Tink 1.24.0 and the guarded plugin simulation outside production.

## P06-27 / 26 / 29 · disposable Android storage and stale connection guard

Require a new process before accepting fixture recovery. Keep original data, refuse key recreation, require independent manifest trust and reject extra delivery fields.

## P06-29 gate depth lifecycle and P06-27 recover Android probe · dc7848cd baseline

Require explicit depth test selection on chart and feed changes.

## P06-29 use Flutter workspace dependency resolution for depth tests · b0dc6bce baseline

Follow existing 05B/C flutter pub get for Linux fixture tests.

## P06-26 validate outer archive paths and record ART and DOM evidence · 97db091e baseline

Distinguish Android runtime from app-context key protection and JVM dispatch doubles.

## P06-29 preserve manual depth retry across foreground transitions · a070fbf5 baseline

Resume must not override provider refusal or exhausted attempts.

## P06-01 reuse witnessed Footprint prefixes and fix P06-29 test imports · d2b54000 baseline

Avoid using a later prefix on rewind. Evaluate gap before prefix reuse.

## P06-12 reject off-grid and pre-archive Replay comparisons · 8aef2619 baseline

Reject a prior close if the underlying candle begins before the admitted archive.

## P06-27 reconcile dependency, notice and shaded runtime evidence · ea3e9555 baseline

Fail rehearsal on evidence changes requiring human review. Never infer release clearance from an empty Tink advisory list.

## P06-23 exercise the provider policy test with a local research worker · c68caf80 baseline

Require a positive test count so a disabled transport cannot silently pass.

## Phase 06 recovery · 2026-12-22 · through 2441ca3f

Count only executed tests. Preserve separate Linux, ART, app-context and physical device verdicts.

## P06-27 · Launch approved isolated app-context qualification · base 97568d5a

Only synthetic Android app qualification authorized. Tink production migration, notice closure and independent private handoff remain blocked.

## P06-23 · Expire stale model catalogs and test delayed policy and plan replies · base e2399bf2

Expired model lists must not be available for inspection or draft selection. Retain observation history.

## P06-27 · Record real application Keystore and interrupted migration results · base 052703f1

Full plugin caller, ARM64, distribution and private signing acceptance remain open.

## P06-23 · Verify catalog and policy recovery and launch Android caller qualification · base 0710c8f9

No Android provider, inference, device or release claim.

## P06-27 · Add isolated candidate SBOM and notice verification plus source identity gate · base 6f779476

Hold release until guarded integration, distribution and private handoff acceptance.

## P06-27 · Record Android dispatcher recovery and candidate identity evidence · base 28e1c3bd

Guard must be staged against the exact plugin. Release activation and in-place upgrade remain unverified.

## P06-27 · Stage guarded Android plugin in the generated TradeLab candidate profile · base 90319dfe

No release switch. Require Android legacy session preservation, exact product graph and review of all application-side exception handlers.

## P06-15 · Bind saved agent reviews to their Pine experiment, source and dataset · base 8d482c5e

Keep rejected scripts distinguishable from successful backtests. Never combine results from two different intents.

## P06-15 · Restore single agent screen declaration and repair digest predicate · base b40fa6b0

No acceptance until archive journey and new negative tests run.

## P06-27 · Protect saved watchlists and risk reviews on storage faults · base acda7da5

Guarded profile is a candidate. No full signed app or device test. Verify remaining storage consumers and reviewer/recipient.

## P06-25 · Protect pending read-only authorization across storage faults · base d57f91ab

P06-25 remains blocked on protected preview and physical S20. No credentials or real broker calls.

## P06-27 · Compile all guarded Java plugin sources against the Flutter profile embedding · base 8b7cd820

No authorization for EP39. Full app-channel behavior, remaining storage consumers and independent private handoff remain open.

## P06-27 · Protect forward diagnostic recovery and enforce warning-free guarded plugin compilation · base e332754b

Production migration, final notices, recipient verification and protected signing still open.

## P06-27 · Recover rate-limited Kotlin fetch with identical pinned Maven mirror · base a1cdfe00

Fallback only on Maven download failure. A hash mismatch is fatal.

## P06-27 · Record Android probe and strict plugin compile outcomes · base 8c5f800e

Before build verify fresh initialization, Flutter channel and storage callers, license and linkage review, active lock and notice transition, signing controls, exact source and private recipient. After separate approval inspect signed artifact, then test in-place S20 update, SQLite, sessions and App Links.

## P06-01 · Preserve unreadable study layout during chart edits · base e651eadc

ARM64 and installed-device paths open.

## P06-27 · Index storage consumers and isolate first-use tests · base 6136b641

Candidate only. Flutter channel, remaining callers, native and license review, promotion, signing and private delivery still open.

## P06-01 · Release completed chart storage futures across remounts · base 669418b6

Device and platform channel remain open.

## P06-27 · Capture first-use results and chart recovery checks · base 305cf1f8

Guarded 1.24.0 profile staged only. Platform channel, remaining caller qualification, distribution review, active promotion and signing controls remain.

## 2026-12-22 · 305cf1f8 regression checkpoint

Accept corrected product runs by SHA. Separate staged dependencies, test-only identities and approved delivery.

## P06-27 · Bind EP39 source, dependency lock and private verifier to guarded storage · base ab058fa7

Flutter channel and caller review, source validation, distribution and signing still open.

## P06-01 · Protect appearance, chart viewport and drawing edits during recovery · base c3c0dc5d

No real process interruption claim for Flutter units. Product host verification pending.

## P06-27 · Retry only rate-limited online Gradle checks with bounded parallelism · base abb300a1

Full channel, caller matrix, license review and private controls pending.

## P06-14 · Protect Quant report snapshots and chart interval and style memory · base 8fdfbe83

Flutter test channel not yet exercised. Android process tests scoped to isolated app.

## P06-27 · Reconcile native and product profile gates with the guarded dependency set · base 0dfcbbf2

Do not infer installed or runtime ARM64 compatibility. No product APK.

## P06-15 · Protect intent and agent timeline independently across failed reads and stale saves · base a651c9ed

Flutter integration APK approval pending. No installed phone acceptance.

## P06-20 · Preserve pending public history on malformed restore or stale completion · base b7b50344

Full runtime Flutter channel and distribution review pending. No S20 or real EP38 precondition.

## P06-27 · Record per-consumer storage coverage and post-integration binary evidence · base 7719c5e5

Separate Flutter probe authorization pending. Confirm signing policy and recipient. Real S20 upgrade is post-install.

## P06-27 · Archive verified post-integration SBOM, attribution and regression receipts · base a2184651

Flutter engine notices, modified plugin and native obligations, remaining callers and private controls open.

## P06-08 · Protect chart interval and indicator favorites from stale editors · base b8e22d5b

Device-specific behavior remains post-install. No EP39 authorization.

## P06-08 · Record b15edf79 chart and research regression outcomes · base b15edf79

Isolated Flutter probe cc6aedda in progress. No product Android artifact.

## 2026-12-22 · Flutter channel cc6aedda and product b15edf79

Preserve existing storage formats. Isolate Tink compatibility and avoid extrapolation to other callers or ARM64.

## P06-27 · Guard Replay checkpoints and named layouts across overlapping chart editors · base 2196fc01

Remaining per-consumer cases, attribution and private delivery. No actual device claims.

## P06-27 · Bind cTrader pending record consumption to the exact restored device proof · base 3e3e5646

No live authentication or credential handling. Caller interruption coverage incomplete.

## P06-27 · Bind product notices and inspect staged ARM64 dependencies for both runtimes · base 18d5ec0b

Do not distribute unresolved native inputs. Effective protected reviewer and recipient still need confirmation.

## P06-27 · Check recipient validity, private output isolation and independent manifest digests · base a0e8f231

One configured reviewer, self-review prevention off. No approval or private recipient recovery inferred from that setting.

## P06-27 · Bind checked background commits, staged Android sources and distribution notices to the product SBOM · base 85f89c8f

Pending Flutter precommit recovery and guarded product graph. Consumer matrix and protected delivery remain open.

## P06-01 · Protect scoped indicator edits against partial decode and concurrent updates · base 867c6876

Study, guarded graph and emulator evidence pending. Other secure consumers and recipient proof remain open.

## P06-01 · Recheck drawing shelf snapshots after confirmation and test remount recovery · base 9aa40634

Do not infer process protection from UI fixtures. Platform coverage, attribution and private approvals remain scoped.

## P06-27 · Fence stale Market Scout receipts, expose reload and exercise signed native reports · base 1bcff47c

Outstanding consumer coverage and attribution reconciliation. Real recipient and signing evidence pending.

## P06-27 · Include the missing CPython HACL attribution and require both signed Quant render journeys · base bd66796a

Await guarded source and recovery CI. Other consumer scenarios, native attribution scope and private recipient remain open.

## P06-27 · Match native Quant capture paths and verify PNG headers, dimensions and hashes · base dec202fa

Wait for corrected capture job and exact product graph. Signing and consumer holds retained.

## 2026-12-22 · P06-27 · 355b1bad · current decision

Preserve previous bytes on uncertain reads, reject stale confirmations and distinguish the precommit probe from a filesystem failure. Use the guarded product notice pin. Keep real delivery disabled.
