# CHANGELOG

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

Added clean and failed close tests.

## P06-27 · [Offline recipient review](evidence/recipient-v2/OFFLINE.md) · dc968257

Added Linux kernel socket restriction and terminal tests. Both phone scripts unchanged from dd5d9b0b.

## P06-27 · Termux enrollment approved for testing only

[13/13 Linux synthetic cases](https://github.com/775878805Osamaha/TradeLab/actions/runs/51137665746/job/157924696723) at d6aa4eb2602a66d70372ed87d16f40f01c4c5a36. Both pinned raw scripts matched SHA-256. New local file round trip rejected wrong password and preserved encrypted key bytes. No Samsung execution attested.

## 2026-12-22 · P06-27 · recipient transition

Retired EP38 delivery route. 12/12 synthetic Linux recipient checks passed locally and on GitHub at bf0707b1258cf1963d3d607631c766b175849514 using the byte-pinned sender. CI job 157735717243 ran all 12. No owner device, real recipient or package tested.



## 2026-12-22 · P06-27 · b80486f9 · current

Validated risk and forward receipt ownership and malformed state, added explicit chart history recovery, blocked stale watchlist writers and protected pinned Quant reports. Killed a synthetic Android process during real preference XML modification and recovered the previous record through two restarts. Reviewed 144 distribution rows and retained 159 notice entries.


## 2026-12-22 · P06-27 · Serialize watchlist ownership and close pinned-report read recovery · prior 656f0d28

Serialize watchlist ownership and close pinned-report read recovery


## 2026-12-22 · P06-27 · Bind 144 private distribution decisions and complete the embedded Expat notices · prior c2431573

Bind 144 private distribution decisions and complete the embedded Expat notices


## 2026-12-22 · P06-27 · Gate a one-time protected public certificate comparison without a build · prior 379d9e86

Gate a one-time protected public certificate comparison without a build


## 2026-12-22 · P06-27 · Protect risk, forward and chart history from stale or unreadable records · prior 88e6c663

Protect risk, forward and chart history from stale or unreadable records


2026-12-21 · Recovered 208c48ea, indexed historical evidence and created Phase 06 ledger.

P06-21 · Reconcile fill price, quantity, fees, event timing, all six marks and cash. Show gross, savings and net. No broker change.

P06-16/17 · Invalidate portfolio marks and assistant context during suspension. Reload a read-only valuation on return and discard previous responses. P06-12 · Add Linux worker peak RSS, p50, p95 and slow request count without changing runtime.

P06-22 · Bind the fixed archived risk report to its instrument, closed UTC time buckets, sample counts and three-bar embargo. Display the training split.

P06-08/22/26 · Indicator keyboard navigation and source formulas, remove repeated RTL split, compare offline package metadata against EP38 floor.

2026-12-21 · Closed the Linux verification checkpoint for cb7cabbd4c73b0d8e3ebb288968a70eeea4d0d4a and linked run artifacts. EP39 remains blocked.

Allow 25 minutes for verify-flutter-range to finish compact Pine evidence. Existing test list and permissions unchanged.

Verified compact Pine editor publication and logged PR completion. No production changes.

P06-17 · Require a current partial reduction confirmation through the SQLite transaction. Reject bids predating entry. Refresh the journal for persisted retries. No schema change.


## 2026-12-21 · Phase 06

aad482b7 · P06-17 suspend and retry guards plus bilingual SQLite journeys. This batch · P06-08 flexible source label and isolated numeric range, P06-27 ws update and dependency inventory.


## Phase 06 · 2026-12-21 · Recovery checks

P06-13/16/17 · add position protection and remaining entry fees to deterministic paper assistant and pre-entry price fences. P06-26 · exercise EP38 schema upgrade. P06-27 · repair offline fixture lock and extend dependency review.

P06-08 · shorten bilingual reset label and assert it fits beside price source.


## 2026-12-21 · 67cc9276 and next batch

P06-28 · expose a closed interval through the existing price-band viewer, with original source ordering and side filters. Keep boundary records out of volume and print counts.


## 2026-12-21 · 517cc527

517cc527 · integrated interval tape filter and disclosure boundary in Footprint. No new dependencies, permissions, live sockets or engines.


## Phase 06 · 2026-12-21

Drain replaced selections before worker reuse. Clear invalid restored targets, coalesce updates and ignore late completions.


## Phase 06 · 2026-12-21

6175932c · retire outdated Replay requests and guard indicator commits. Next batch isolates assistant sessions and pins previously observed workflow revisions.


## Phase 06 · 2026-12-21

632397af · assistant scoped sessions, 38 direct pins. Follow-up · lazy list navigation correction, study geometry and rewind tests, CI SBOM supplement.


## Phase 06 · 2026-12-21

084bff1e · scoped study height, assistant navigation, CI inventory. Follow-up · cap Replay during drag and capture both locales.


## Phase 06 · 2026-12-21

0dd7bd84 · live drag limit, disabled conflicting transport and stale slider retirement. Follow-up · register axis and Arabic fonts for Linux evidence, attach OSV and wheel results.


## Phase 06 · 2026-12-21

6aed09a7 · font aliases. Follow-up · move capture to an independent Flutter test file using the same synthetic fixture.


## Phase 06 · 2026-12-21

95a47248 · independent Replay capture test and shared candle fixture. Documentation checkpoint records final evidence, previously failed checks and next recovery scenario.


## Phase 06 · 2026-12-21

Replay cross-market UTC fence, late frame identity, seek cancellation, presentation dialog retirement and future drawing test. AHV10 ledger corrected from unrelated paper upgrade entries.


## Phase 06 · 2026-12-21

db553177 · preserve closed market time and reject stale replies. Next · existing saved agent receipt route from assistant, deadline and stale catalog protection, dependency-only profile report and runtime inspection.


## Phase 06 · 2026-12-21

Correct assistant port, remove installer from generated runtime, restrict DOM to covered levels and retain opt-in sequence samples.

## Phase 06 · 2026-12-21 · P06-27 / P06-26 / P06-29 / P06-08

845ad6da · Staged pubspec and profile SBOM. Follow-up · OSV graph comparison, native notice fingerprints, stricter signer parsing, historical publication boundary, indicator removal and scope reset.

## 3078181d · 2026-12-21

3078181d · verified OSV response coverage, added upstream notices, rejected disguised payloads, pinned expected registered signer on attest, fixed buffered quote publication and stale study selection. Offline EP39 fixture and audit receipts indexed here.

## P06-26/27 · profile source

P06-27 · Lock validation and pin review. P06-26 · verify generated integrated host text against EP38 signer evidence.

## 55e067d5 · graph verified and product integration pending

Add chart-accessible Spot DOM, liquidity history, persistent indicator selection, late research suppression, linked on-chain checks and license collection. Preserve test dependencies in development.

## 884ff862 · investigation and correction

Correct Dart opener callback parameter names. Extend native gate to exact runtime receipts and reject count, ABI, archive or module drift.

## b94a48ad · product verified, binary inventory submitted

Product 884ff8629240f5bc44c03a3981488b5e0443ca40 added the chart depth route, preset storage, time-limited research and linked mint checks. b94a48ad007a965f9ff05b551e8d000d6c861374 corrected the Dart test harness and added strict whole-archive comparisons. This record persists the captured views, advisory scopes, notices, SBOM and an offline evidence checker.

## P06-27 · separate resolution and signing inspection

Run ep39_source after external binary inventory and offline comparison.

## P06-27 · external artifact identity

[02842445](https://github.com/775878805Osamaha/TradeLab/actions/runs/50846726374) ARM64 passed. External inventory rejected an unknown or repeated coordinate. Record each reference and require identical file paths on repetition. Reject unknown coordinates and conflicting files. No APK or signing. Diagnosis pending CI.

## 5d10ac38 · verified external files

Added binary hashes to CycloneDX and the register, verified native origin in CI, pinned the external report and added a negative missing-entry check locally.

## 053b2566 · distribution follow-up

Collect exact source notices, embedded JAR identities and public depth timing.

## e357e929 · source evidence and private rehearsal

Pin profile tool downloads, rehearse protected delivery with temporary credentials only, add attribution register, Samsung acceptance plan, chart DOM totals and agent freshness.

## 602932ee · owner binding and disclosure

Add linked native terms, CC BY attribution, protobuf terms, header review and private gate. Exercise real generated archive with the pinned public anchor in disposable staging.

## P06-27 and P06-29 · isolated candidate and public depth

Added isolated Gradle candidate check, BTCUSDT diff-depth observation with reconnect tests, archive and inert receipts, and bilingual DOM captures.

## EP39 · third-party terms and freshness

Added the Kotlin source attribution map, JVM dependency texts, generated asset pin and reconciliation checks. Extended chart depth expiry and controlled reconnect coverage.

## 7ada313d · source verification

Archived 7ada313d verification and inert receipt with explicit retry and skipped-step accounting.

## P06-27 · storage isolation and chart evidence

Added isolated JVM storage checks, shaded inventory, scope-specific chart styling, Pine evidence invalidation and fixed-range volume delta.

## P06-27 · version fields and distribution evidence

Scoped pending style writes, added runtime version guard, recipient binding and seven negative delivery cases. Updated notice coverage and both SBOMs.

## d0037628 · source qualification

Saved release evidence, scoped failures and retries. No activation, signing or deployment.

## P06-27 / 26 / 29 · disposable Android storage and stale connection guard

Bound pending DOM connections and tighten receipt schema, source and recipient tests. Recheck conditional credits in inert CI. Separate Android fixture development from product code.

## P06-29 gate depth lifecycle and P06-27 recover Android probe · dc7848cd baseline

Added a dedicated Linux Flutter workflow and inactive mount guard.

## P06-29 use Flutter workspace dependency resolution for depth tests · b0dc6bce baseline

Corrected spot-depth-contract dependency setup.

## P06-26 validate outer archive paths and record ART and DOM evidence · 97db091e baseline

New outer member validation and inert tests. Fixed stale Android run status.

## P06-29 preserve manual depth retry across foreground transitions · a070fbf5 baseline

Persist manual retry state in DOM screen and add widget tests for each refusal kind.

## P06-01 reuse witnessed Footprint prefixes and fix P06-29 test imports · d2b54000 baseline

Add branch Footprint fixture workflow and direct failure type imports.

## P06-12 reject off-grid and pre-archive Replay comparisons · 8aef2619 baseline

Added Replay comparison limits and focused workflow.

## P06-27 reconcile dependency, notice and shaded runtime evidence · ea3e9555 baseline

Added coverage consistency check to inert workflow.

## P06-23 exercise the provider policy test with a local research worker · c68caf80 baseline

New targeted provider policy workflow.

## Phase 06 recovery · 2026-12-22 · through 2441ca3f

Reconciled targeted workflow logs and per-task checkpoints. No runtime changes in this checkpoint.

## P06-27 · Launch approved isolated app-context qualification · base 97568d5a

Launch approved isolated app-context qualification

## P06-23 · Expire stale model catalogs and test delayed policy and plan replies · base e2399bf2

Expire stale model catalogs and test delayed policy and plan replies

## P06-27 · Record real application Keystore and interrupted migration results · base 052703f1

Record real application Keystore and interrupted migration results

## P06-23 · Verify catalog and policy recovery and launch Android caller qualification · base 0710c8f9

Verify catalog and policy recovery and launch Android caller qualification

## P06-27 · Add isolated candidate SBOM and notice verification plus source identity gate · base 6f779476

Add isolated candidate SBOM and notice verification plus source identity gate

## P06-27 · Record Android dispatcher recovery and candidate identity evidence · base 28e1c3bd

Record Android dispatcher recovery and candidate identity evidence

## P06-27 · Stage guarded Android plugin in the generated TradeLab candidate profile · base 90319dfe

Stage guarded Android plugin in the generated TradeLab candidate profile

## P06-15 · Bind saved agent reviews to their Pine experiment, source and dataset · base 8d482c5e

Bind saved agent reviews to their Pine experiment, source and dataset

## P06-15 · Restore single agent screen declaration and repair digest predicate · base b40fa6b0

Restore single agent screen declaration and repair digest predicate

## P06-27 · Protect saved watchlists and risk reviews on storage faults · base acda7da5

Protect saved watchlists and risk reviews on storage faults

## P06-25 · Protect pending read-only authorization across storage faults · base d57f91ab

Protect pending read-only authorization across storage faults

## P06-27 · Compile all guarded Java plugin sources against the Flutter profile embedding · base 8b7cd820

Compile all guarded Java plugin sources against the Flutter profile embedding

## P06-27 · Protect forward diagnostic recovery and enforce warning-free guarded plugin compilation · base e332754b

Protect forward diagnostic recovery and enforce warning-free guarded plugin compilation

## P06-27 · Recover rate-limited Kotlin fetch with identical pinned Maven mirror · base a1cdfe00

Recover rate-limited Kotlin fetch with identical pinned Maven mirror

## P06-27 · Record Android probe and strict plugin compile outcomes · base 8c5f800e

Record Android probe and strict plugin compile outcomes

## P06-01 · Preserve unreadable study layout during chart edits · base e651eadc

Preserve unreadable study layout during chart edits

## P06-27 · Index storage consumers and isolate first-use tests · base 6136b641

Index storage consumers and isolate first-use tests

## P06-01 · Release completed chart storage futures across remounts · base 669418b6

Release completed chart storage futures across remounts

## P06-27 · Capture first-use results and chart recovery checks · base 305cf1f8

Capture first-use results and chart recovery checks

## 2026-12-22 · 305cf1f8 regression checkpoint

305cf1f8 · 05B, 05C and storage UI passed, seven jobs. UI checks include 13 recovery and four study cases. Two older 6136b641 runs (51054280538 and 51054280627) were still in progress at review, excluded from acceptance.

## P06-27 · Bind EP39 source, dependency lock and private verifier to guarded storage · base ab058fa7

Bind EP39 source, dependency lock and private verifier to guarded storage

## P06-01 · Protect appearance, chart viewport and drawing edits during recovery · base c3c0dc5d

Protect appearance, chart viewport and drawing edits during recovery

## P06-27 · Retry only rate-limited online Gradle checks with bounded parallelism · base abb300a1

Retry only rate-limited online Gradle checks with bounded parallelism

## P06-14 · Protect Quant report snapshots and chart interval and style memory · base 8fdfbe83

Protect Quant report snapshots and chart interval and style memory

## P06-27 · Reconcile native and product profile gates with the guarded dependency set · base 0dfcbbf2

Reconcile native and product profile gates with the guarded dependency set

## P06-15 · Protect intent and agent timeline independently across failed reads and stale saves · base a651c9ed

Protect intent and agent timeline independently across failed reads and stale saves

## P06-20 · Preserve pending public history on malformed restore or stale completion · base b7b50344

Preserve pending public history on malformed restore or stale completion

## P06-27 · Record per-consumer storage coverage and post-integration binary evidence · base 7719c5e5

Record per-consumer storage coverage and post-integration binary evidence

## P06-27 · Archive verified post-integration SBOM, attribution and regression receipts · base a2184651

Archive verified post-integration SBOM, attribution and regression receipts

## P06-08 · Protect chart interval and indicator favorites from stale editors · base b8e22d5b

Protect chart interval and indicator favorites from stale editors

## P06-08 · Record b15edf79 chart and research regression outcomes · base b15edf79

Record b15edf79 chart and research regression outcomes

## 2026-12-22 · Flutter channel cc6aedda and product b15edf79

cc6aedda · synthetic com.tradelab.storageprobe.flutter code 1. Android 13 API 33 x86_64, ephemeral debug certificate, no INTERNET permission. UI taps reached STAGED 2397, RECOVERED 3582, RESTARTED 4106 across force-stops. Product appearance service, queue and plugin guard matched b15edf79 byte-for-byte.

## P06-27 · Guard Replay checkpoints and named layouts across overlapping chart editors · base 2196fc01

Guard Replay checkpoints and named layouts across overlapping chart editors

## P06-27 · Bind cTrader pending record consumption to the exact restored device proof · base 3e3e5646

Bind cTrader pending record consumption to the exact restored device proof

## P06-27 · Bind product notices and inspect staged ARM64 dependencies for both runtimes · base 18d5ec0b

Bind product notices and inspect staged ARM64 dependencies for both runtimes

## P06-27 · Check recipient validity, private output isolation and independent manifest digests · base a0e8f231

Check recipient validity, private output isolation and independent manifest digests

## P06-27 · Bind checked background commits, staged Android sources and distribution notices to the product SBOM · base 85f89c8f

Bind checked background commits, staged Android sources and distribution notices to the product SBOM

## P06-01 · Protect scoped indicator edits against partial decode and concurrent updates · base 867c6876

Protect scoped indicator edits against partial decode and concurrent updates

## P06-01 · Recheck drawing shelf snapshots after confirmation and test remount recovery · base 9aa40634

Recheck drawing shelf snapshots after confirmation and test remount recovery

## P06-27 · Fence stale Market Scout receipts, expose reload and exercise signed native reports · base 1bcff47c

Fence stale Market Scout receipts, expose reload and exercise signed native reports

## P06-27 · Include the missing CPython HACL attribution and require both signed Quant render journeys · base bd66796a

Include the missing CPython HACL attribution and require both signed Quant render journeys

## P06-27 · Match native Quant capture paths and verify PNG headers, dimensions and hashes · base dec202fa

Match native Quant capture paths and verify PNG headers, dimensions and hashes

## 2026-12-22 · P06-27 · 355b1bad · current decision

Chart templates, Replay slots and drawing confirmations reject stale copies. Study styles reject partial decode and recheck inherited values. Scout refreshes a validated witness before edits. Preview cold returns no longer launch on failed persistence. The Android default plugin checks commit results and blocks its uncertain process cache. See [matrix](evidence/P06-27-CONSUMERS.md).

Last product Dart and regression source bd66796acea5a62c94f03983ac8fcf49f22176c3 passed all five workflows. Release input revision dec202fa5718e830f0dc56994003f5c305ae1889 updates the product notice pin, bundle and SBOM. Its storage job failed after the tests because the capture check omitted native-. The follow-up 355b1badeccefe503fb34e114a2f63e12e7ab27c changes only the recovery workflow and documentation. Do not treat any documentation commit as a binary qualification.
