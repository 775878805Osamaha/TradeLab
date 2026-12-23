# PROGRESS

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

[CI 51164432862](https://github.com/775878805Osamaha/TradeLab/actions/runs/51164432862/job/158017860605) at 90a548077730e20ec50e596fe73db82f88a9e7c4 passed 17 Flutter tests and four Python transport cases. The DOM displays signed bid versus ask size imbalance over 1, 5, 10 or 20 levels per side. Sum each side with BigInt, round the signed difference divided by the combined quantity to 0.01 percentage points. Hide on disconnect and use an em dash for insufficient coverage. No fill inference or live feed claim. Keep isolated from EP39. Check sustained live venue reconnection separately. Integration release decisions remain on integration/ai-quant-lab.

### Earlier branch notes

## P06-29 · Resume sequence protection · aa2ccfdd

[CI 51162724640](https://github.com/775878805Osamaha/TradeLab/actions/runs/51162724640/job/158011928081) at aa2ccfdde97b9d97673da4ace7e60726f5337450 passed 15/15 Flutter depth cases and 4/4 transport cases. After suspension BTC → ETH → BTC accepts a lower independent ETH sequence and rejects a duplicate BTC snapshot. Only high-water IDs for at most 20 inactive markets are retained, no previous quotes. No live feed or phone performance claim. Keep this branch separate from EP39. Continue venue reconnect and manual refusal checks. Refer to integration/ai-quant-lab for release decisions.

### Earlier branch notes

## P06-29 · Symbol lifecycle · c4e93dca

[CI 51162144931](https://github.com/775878805Osamaha/TradeLab/actions/runs/51162144931/job/158009957583) at c4e93dcad1e13e7b03e29dd027904aacaf491dcf passed 14/14 Flutter depth tests and 4/4 Python transport tests. BTC → ETH → BTC revokes a pending socket and clears the previous DOM and heatmap. Synthetic widget and transport evidence only. Keep isolated from EP39. Check mobile resume with a revoked market and preserved manual refusal. Live venue qualification remains open. Release state belongs to integration/ai-quant-lab, request 51161459818.

### Earlier branch notes

## P06-29 · Isolated transport diagnostic · 711c2930

Isolated diagnostics commit 711c29301ff5b5660f1544c663bfa6d88ce77bae. Reproduced stale qualification after WebSocket exit raised ConnectionError. Revoke qualification on exception. Local synthetic unittest 4/4 including clean close. No push CI observed, no live feed or phone coverage. EP39 unchanged and NO-GO. Review isolated diagnostics before integration. Sustained Hyperliquid and mobile reconnect remain open.

## P06-27 · [Offline recipient review](evidence/recipient-v2/OFFLINE.md) · dc968257

Offline recipient review completed. [15/15 Linux synthetic tests](https://github.com/775878805Osamaha/TradeLab/actions/runs/51145656191/job/157952558862) at dc968257547e6b7a037d734aef813f3e4a4cb41a. Socket control killed by SIGSYS. PTY enrollment, incorrect passphrase rejection and recovery preserved both files. No Samsung evidence.

## P06-27 · Termux enrollment approved for testing only

Owner authorized independent Termux enrollment and inert qualification only. No EP39 build or distribution. Protected signer matches EP38. Private delivery remains OWNER_ACTION_REQUIRED and source designation BLOCKED.

## 2026-12-22 · P06-27 · recipient transition

Protected signer job 157703763283 succeeded. EP38 recipient unavailable, no reuse. New offline phone recipient proposed only. 12/12 synthetic Linux recipient checks passed locally and on GitHub at bf0707b1258cf1963d3d607631c766b175849514 using the byte-pinned sender. CI job 157735717243 ran all 12. No owner device, real recipient or package tested.



## 2026-12-22 · P06-27 · b80486f9 · current

Validated risk and forward receipt ownership and malformed state, added explicit chart history recovery, blocked stale watchlist writers and protected pinned Quant reports. Killed a synthetic Android process during real preference XML modification and recovered the previous record through two restarts. Reviewed 144 distribution rows and retained 159 notice entries.


## 2026-12-22 · P06-27 · Serialize watchlist ownership and close pinned-report read recovery · prior 656f0d28

Watchlist rejects lossy decode and conflicting owner commits, blocks further saves after write failure and reuses the restore action. Pinned report retry test preserves prior bytes. Added guarded profile triggers for all four changed product paths.


## 2026-12-22 · P06-27 · Bind 144 private distribution decisions and complete the embedded Expat notices · prior c2431573

Added 97 distinct Expat copyright lines, MIT terms and CC0 attribution. Compared 42 conditional identities against the resolved set. 135 approved, four local bridges restricted to owner and five lint tools excluded from runtime. New ZIP SHA-256 a371f00b4b74104b0a27909627aa2fbf7f06d47c7f08173a8204d7aab86c0605.


## 2026-12-22 · P06-27 · Gate a one-time protected public certificate comparison without a build · prior 379d9e86

Owner approved a certificate-only comparison and revalidation of the previous recipient. Environment metadata shows one reviewer and integration branch only. No checkout, no signing and no upload. [Recipient test](evidence/EP39-RECIPIENT-CHECK.md).


## 2026-12-22 · P06-27 · Protect risk, forward and chart history from stale or unreadable records · prior 88e6c663

Refuse import over malformed receipts. Queue restores behind pending writes, fence old widget replies and let the user reload saved history after conflict. Added 13 fault cases. Isolated Android experiment 337439f5 observes actual XML modifications and checks for backup and partial file.


Recovered seven commits and 20 files since b89a5b33. Last test fixed ROC schema. No Samsung claim.

8f2feca5 verified rendering for both gap cases. P06-16/17 resume and P06-12 measurement queued for CI.

6af49ffd · 14 mathematics, 19 conditional risk, 2 bilingual paper and 5 chart research tests passed. IPC distribution recorded. No private fixtures loaded. Next P06-08/22/26.

cb7cabbd4c73b0d8e3ebb288968a70eeea4d0d4a · 9 of 10 runs successful. Flutter range cancelled at step 42. 84 synthetic settings with prefix checks, bilingual chart settings, stale quote rejection, fixed Android code floor. No device signoff.

f2a7e308c8a726d8c087371c2af3a2d5c03ea844 closed the prior cancellation, with the same product and tests. The first comparison still shows the historical cancellation. Next P06-17. Compact Arabic source picker truncates the selected label on the 320×440 test surface, although the formula is visible. Track full label accessibility on device.


## 2026-12-21 · Phase 06

P06-17 simulated reduction across suspend and explicit retry exercised on Linux in both locales. Device lifecycle still open.


## Phase 06 · 2026-12-21 · Recovery checks

a45520c1 did not qualify because four workflows rejected the old lock digest. New changes await workflow results. Local offline gateway 201/201. SQLite upgrade dry run succeeded.


## 2026-12-21 · 67cc9276 and next batch

New evidence for P06-13/16/17/26 and restored gateway qualification. Interval tape in progress on the existing Footprint route.


## 2026-12-21 · 517cc527

P06-28 verified within the closed synthetic interval. Same-timestamp 1003 and 1004 retain order and total 9, excluding witness 1005. Side filters restore on opening another interval. No future price admission.


## Phase 06 · 2026-12-21

P06-12 and P06-01 · coverage for restore ordering and manual step cancellation on Linux. P06-13 history isolation in test.


## Phase 06 · 2026-12-21

P06-13 isolated context test passed at 632397af. Bilingual route acceptance withheld pending the correction. P06-01 height restoration under test.


## Phase 06 · 2026-12-21

084bff1e · corrected both bilingual archive test failures. Next verify pre-release rewinds, late events from retired sliders and market switch.


## Phase 06 · 2026-12-21

P06-01/12 · bilingual scrub functional checks passed. Recheck PNG text before accepting the captures. P06-27 · partial inventory validation, no distribution clearance.


## Phase 06 · 2026-12-21

6aed09a7 · isolated chart test follow-up required due to off-screen hit.


## Phase 06 · 2026-12-21

95a47248 · isolated font fixture and private preflight pass. Both chart images readable and checked. Remaining source, timeframe and drawing recovery combinations stay partial.


## Phase 06 · 2026-12-21

P06-12 / P06-01 and P06-06 · pending worker, cancellation, close and drawing restoration checks in CI.


## Phase 06 · 2026-12-21

Assistant, provider, native extension and profile dependency checks in progress. No permission changes.

## Phase 06 · 2026-12-21 · P06-27 / P06-26 / P06-29 / P06-08

58a9c3dd recovered. Assistant to saved report verified on synthetic Linux journey. 845ad6da native and profile jobs passed. New regression tests reproduce early quotes and ambiguous signer acceptance before correction. Study lane retirement now clears stale visibility and selection.

## 3078181d · 2026-12-21

3078181d product and tests. Confirmed 4 former-only advisory IDs and no current OSV matches in isolated 119-coordinate profile, 8 ARM64 host libraries and 54 extension hashes. Retired study state, buffered quote and signer regressions covered. Keep Phase 06 open.

## P06-26/27 · profile source

P06-26/27 staged approved Pub lock and 52-module Gradle lock. Test manifest unchanged. Host metadata and signed EP38 report compared.

## 55e067d5 · graph verified and product integration pending

Repeated strict release graph in the same CI cache with network and offline. New chart depth, saved study selection, timeout recovery and on-chain evidence review pending Flutter CI.

## 884ff862 · investigation and correction

884ff862 passed the time-limited agent retry and shared mint evidence tests. Dart rejected duplicate underscore parameters in the new depth test. Corrected the parameter names.

## b94a48ad · product verified, binary inventory submitted

Main chart → workspace → DOM and liquidity connected for eligible public Binance Spot context only. Chart presets persist by symbol and interval. Research timeout retires the previous read. Risk can compare two independently pinned reports without granting an execution permission.

## P06-27 · separate resolution and signing inspection

Moved final template inspection after all unsigned Gradle tasks.

## P06-27 · external artifact identity

[02842445](https://github.com/775878805Osamaha/TradeLab/actions/runs/50846726374) ARM64 passed. External inventory rejected an unknown or repeated coordinate. Record each reference and require identical file paths on repetition. Reject unknown coordinates and conflicting files. No APK or signing. Diagnosis pending CI.

## 5d10ac38 · verified external files

Verified 48 distinct external binaries across online and offline resolution. Four additional records are three selectors and a BOM. Matched both native archive identities. Rechecked 119 advisory rows. See the evidence index for receipts.

## 053b2566 · distribution follow-up

Recovered 053b2566 and matched all 13 records. Added source archive and public data collection without app assembly.

## e357e929 · source evidence and private rehearsal

Retrieved 41 matching source archives plus Flutter ARM64 distribution and sky_engine notices. Verified both engine native files against published JAR. Added cumulative DOM, receive time, stale agent fencing and private fixture path.

## 602932ee · owner binding and disclosure

Two independent attribution captures matched. Main assistant withdraws tools on a broken grid and retires an agent lease when candle values change without advancing the timestamp. DOM disconnect test harness corrected.

## P06-27 and P06-29 · isolated candidate and public depth

Both generated archives match the EP38 public import anchor projections. The digest is independent of the APK signing certificate. The fixture round trip and its five rejection cases passed.

## EP39 · third-party terms and freshness

Verified Kotlin 2.4.20 JVM and shared source origins and four third-party license texts. Verified two internal coroutine 1.8.1 version markers and upstream attribution. Lifecycle-common-java8 2.7.0 source and binary both contain only a version manifest. No blanket distribution authorization.

## 7ada313d · source verification

Verified 7ada313d including Android source staging, controlled mobile depth expiry, inert transport and unchanged approved dependency profile.

## P06-27 · storage isolation and chart evidence

The candidate has an independent Maven inventory and unchanged production lock. Linux synthetic keyset interop passed without touching Android data.

## P06-27 · version fields and distribution evidence

Exact engine ZIP matched 454 Java classes and two ARM64 libraries. Four JCIP credits are now explicit. Conditional source attribution only.

## d0037628 · source qualification

The scoped style regression now passes unchanged. Verification on the Gradle-resolved JARs confirmed candidate RuntimeVersion 4.33.6. No product dependency substitution.

## P06-27 / 26 / 29 · disposable Android storage and stale connection guard

Local Java compilation and manifest check only for the separate application. Three DEX files compiled. Linux delivery tests 4 passed, 0 failed, 0 skipped, including 12 negative cases. Notice check matched 155 records, 42 identities and 40 conditional credit mappings. Flutter lifecycle tests pending Actions.

## P06-29 gate depth lifecycle and P06-27 recover Android probe · dc7848cd baseline

Recovered three green workflows, detected missing depth coverage, isolated adb fix and added targeted gate.

## P06-29 use Flutter workspace dependency resolution for depth tests · b0dc6bce baseline

Separated Flutter workspace tests from generated profile verification.

## P06-26 validate outer archive paths and record ART and DOM evidence · 97db091e baseline

Android test reached ART. Linux depth gate passed. Guarded future package inspection.

## P06-29 preserve manual depth retry across foreground transitions · a070fbf5 baseline

Both 05B/C workflows on b0dc6bce passed. Dedicated gate superseded its setup failure on 97db091e.

## P06-01 reuse witnessed Footprint prefixes and fix P06-29 test imports · d2b54000 baseline

Fixed missing direct Dart import and introduced a one-entry cumulative delta cache.

## P06-12 reject off-grid and pre-archive Replay comparisons · 8aef2619 baseline

8aef2619 targeted suites green. New comparison window guard.

## P06-27 reconcile dependency, notice and shaded runtime evidence · ea3e9555 baseline

Joined baseline scan to register and 42 binary rows. Added six negative checks.

## P06-23 exercise the provider policy test with a local research worker · c68caf80 baseline

Confirmed desktop provider policy test skipped without transport arguments. Added an independent execution check.

## Phase 06 recovery · 2026-12-22 · through 2441ca3f

Recovered dc7848cd. Product ea3e9555, evidence check c68caf80, policy workflow 2441ca3f. Supersedes pending statuses for the runs listed in TEST-RESULTS.

## P06-27 · Launch approved isolated app-context qualification · base 97568d5a

Isolated branch audit/ep39-api33-storage-4554752a at b02a5c0b replaces shell-only testing with ephemeral signing, an independent UID and forced process boundaries.

## P06-23 · Expire stale model catalogs and test delayed policy and plan replies · base e2399bf2

Expire the local model selection after two minutes, reject stale modal results and preserve the saved draft. Explicit refresh only.

## P06-27 · Record real application Keystore and interrupted migration results · base 052703f1

b02a5c0b · Android 13 API 33 x86_64 application UID passed. Ephemeral independent signer, package com.tradelab.storageprobe.ep39 version 1. No EP38, ARM64 or Samsung access.

## P06-23 · Verify catalog and policy recovery and launch Android caller qualification · base 0710c8f9

052703f1 · all 4 workflows and 10 jobs passed. Model expiry, stale selection, worker failure and plan rewind passed on Flutter Linux.

## P06-27 · Add isolated candidate SBOM and notice verification plus source identity gate · base 6f779476

Android Keystore b02a5c0b passed three distinct processes on API 33 x86_64. Expanded 3af6ff5c caller test pending. Candidate documents under evidence/candidate-1.24 only.

## P06-27 · Record Android dispatcher recovery and candidate identity evidence · base 28e1c3bd

3af6ff5c · Android 13 x86_64 real Keystore in com.tradelab.storageprobe.ep39 passed. PIDs 2377, 2887 and 3251. No ARM64/Samsung claim.

## P06-27 · Stage guarded Android plugin in the generated TradeLab candidate profile · base 90319dfe

Product host candidate substitutes the guarded plugin in its disposable Gradle project and pins Tink 1.24.0 without altering Pub cache, installed apps or signing.

## P06-15 · Bind saved agent reviews to their Pine experiment, source and dataset · base 8d482c5e

Agent review requires matching intent on reopen and matching Pine receipt pins for completed sessions. Only complete verified results expose Pine metrics.

## P06-15 · Restore single agent screen declaration and repair digest predicate · base b40fa6b0

Restored the original single screen body with the additional receipt checks.

## P06-27 · Protect saved watchlists and risk reviews on storage faults · base acda7da5

a8218c3f used the same staged guard as 8d482c5e against an older synthetic encrypted preference. Three Android processes passed 36 fault/recovery pairs. New watchlist and risk UI prevent writes after failed reads.

## P06-25 · Protect pending read-only authorization across storage faults · base d57f91ab

Guard callback re-entry. Do not remove an unreadable or superseded pending record. Restore busy flag after cleanup errors. No account or scope activation.

## P06-27 · Compile all guarded Java plugin sources against the Flutter profile embedding · base 8b7cd820

Android 13 Keystore a8218c3f passed. Candidate profile 8d482c5e resolved 48 files. Added undoubled Java compilation for all nine production plugin sources.

## P06-27 · Protect forward diagnostic recovery and enforce warning-free guarded plugin compilation · base e332754b

a8218c3f isolated Android Keystore and 8d482c5e product graph passed. e332754b compiled all 9 plugin sources but emitted 18 Kotlin annotation warnings. New gate adds pinned Kotlin stdlib and -Werror.

## P06-27 · Recover rate-limited Kotlin fetch with identical pinned Maven mirror · base a1cdfe00

Verified 13 storage UI cases including forward retry. Kotlin 2.4.20 matched SHA-256 from both Maven Central and mirror.

## P06-27 · Record Android probe and strict plugin compile outcomes · base 8c5f800e

a8218c3f API 33 x86_64 Keystore passed in three processes. Candidate graph 8d482c5e and candidate notices 28e1c3bd remain staged. Watchlist, risk and forward retries passed.

## P06-01 · Preserve unreadable study layout during chart edits · base e651eadc

Study drag stays in memory until valid restore or confirmed absence. Serialized preset writes recheck existing enum values.

## P06-27 · Index storage consumers and isolate first-use tests · base 6136b641

See [22 storage consumers](evidence/P06-27-CONSUMERS.md). Legacy Keystore a8218c3f passed. cc1f681f adds separate first use, synthetic namespace and RSA identity check.

## P06-01 · Release completed chart storage futures across remounts · base 669418b6

Retain only pending writes. Clear completed futures by identity so the next restore does not depend on an earlier widget test clock.

## P06-27 · Capture first-use results and chart recovery checks · base 305cf1f8

cc1f681f API 33 x86_64 passed, including new synthetic store, legacy store and interruption in three processes. [Android detail](evidence/P06-27-ANDROID.md) · [Caller inventory](evidence/P06-27-CONSUMERS.md).

## 2026-12-22 · 305cf1f8 regression checkpoint

P06-02 watchlist, P06-18 risk and forward, P06-01 study layouts now guard failed or invalid restores in the tested paths. P06-15 bilingual agent receipt and reopening journeys passed. P06-23 expiry and delayed responses passed. P06-25 synthetic callback tests passed 19/19, live path remains blocked.

## P06-27 · Bind EP39 source, dependency lock and private verifier to guarded storage · base ab058fa7

Product input lock and Maven SBOM now select Tink 1.24.0. Host requires the guarded source tree and verified binary inputs. Receipt verifier and assets bind the same reviewed notice digest. Default RSA/CBC format preserved.

## P06-01 · Protect appearance, chart viewport and drawing edits during recovery · base c3c0dc5d

Serialize display and viewport saves, validate prior records, and recheck shelf contents and revealed anchors after confirmation. Guard drawing rail updates.

## P06-27 · Retry only rate-limited online Gradle checks with bounded parallelism · base abb300a1

c3c0dc5d product lock, guarded source, binary verifier, notice pin. 51057124935 inert checks passed.

## P06-14 · Protect Quant report snapshots and chart interval and style memory · base 8fdfbe83

Reject stale cross-screen pins and removals until reload. Keep unreadable intervals intact, serialize style and interval I/O without retaining completed futures.

## P06-27 · Reconcile native and product profile gates with the guarded dependency set · base 0dfcbbf2

Check full ARM64 payload and CPython notices. Require unchanged binary records except three pinned replacements. Keep Tink 1.9.0 outside product for legacy compatibility tests.

## P06-15 · Protect intent and agent timeline independently across failed reads and stale saves · base a651c9ed

Intent and timeline independently retry failed reads. Compare stored bytes before changing intent, timeline, risk, forward and non-Replay assistant history.

## P06-20 · Preserve pending public history on malformed restore or stale completion · base b7b50344

Validate existing and proposed bookmarks, keep corrupt records unchanged, and serialize completion against current requests. Include the intent screen suite explicitly in recovery CI.

## P06-27 · Record per-consumer storage coverage and post-integration binary evidence · base 7719c5e5

Product 7719c5e5. [22 consumer rows](evidence/P06-27-CONSUMERS.md) distinguish store reopen, simulated errors and missing Android interruptions. [Source inputs](evidence/EP39-DISTRIBUTION.md) updated.

## P06-27 · Archive verified post-integration SBOM, attribution and regression receipts · base a2184651

7719c5e5 all 3 runs passed. b7b50344 all 5 runs passed. [317 product inputs and 119 license records](evidence/product-592001/README.md). Flutter test only approved separately. cc6aedda pending.

## P06-08 · Protect chart interval and indicator favorites from stale editors · base b8e22d5b

Keep normal chart interval selection available after favorite read failure. Validate supported values and recheck ownership before writes. Preserve unknown indicator IDs instead of filtering them into a replacement record.

## P06-08 · Record b15edf79 chart and research regression outcomes · base b15edf79

Product b15edf79 passed all five push runs. [Caller coverage](evidence/P06-27-CONSUMERS.md) updated. Keep untested cells open.

## 2026-12-22 · Flutter channel cc6aedda and product b15edf79

Product b15edf79 · 5 successful push workflows. Recovery 36, studies 4, favorites 6, DOM 13. Pine 957 passed / 4 skipped. Companion 55 passed / 1 skipped. Replay 14 passed. The historical VectorBT comparison was not rerun.

## P06-27 · Guard Replay checkpoints and named layouts across overlapping chart editors · base 2196fc01

Compare restored checkpoint bytes before saving or retiring the matching scope. Require explicit restore after read or commit failure. Check the original layout after modal edits.

## P06-27 · Bind cTrader pending record consumption to the exact restored device proof · base 3e3e5646

Serialize callback owners across screens. On unreadable or malformed startup preserve bytes and block automatic reconnect. Require proof equality before consuming a return. Keep read-only accounts scope.

## P06-27 · Bind product notices and inspect staged ARM64 dependencies for both runtimes · base 18d5ec0b

Engine origin reconciled with pinned Maven binaries including 454 classes and two native payloads. Verified plugin BSD license. Added modification notes and corrected nested Protobuf version. Verify every staged ELF dependency.

## P06-27 · Check recipient validity, private output isolation and independent manifest digests · base a0e8f231

Output exclusively to a fresh private directory, reject redirects, require a canonical receipt and independently authenticated digest, and check the pinned public recipient certificate validity interval. No production key used.

## P06-27 · Bind checked background commits, staged Android sources and distribution notices to the product SBOM · base 85f89c8f

Guarded default plugin now checks commit acknowledgement and refuses uncertain cached state until restart. Preserve alias, cipher format and guarded read behavior. Profile checks eight fingerprints.

## P06-01 · Protect scoped indicator edits against partial decode and concurrent updates · base 867c6876

Indicator pane queues reads with writes, validates the entire record and compares the observed style again before save. Retry after a fault reloads prior state. Replay remains presentation only.

## P06-01 · Recheck drawing shelf snapshots after confirmation and test remount recovery · base 9aa40634

Queue shelf reads and reject restore if its bytes changed while the user confirmed. Keep existing chart anchors and isolate replay.

## P06-27 · Fence stale Market Scout receipts, expose reload and exercise signed native reports · base 1bcff47c

Market Scout uses the shared queue and a validated exact-byte witness. Reload on demand and invalidate an old experiment on widget changes. Updated six consumer rows.

## P06-27 · Include the missing CPython HACL attribution and require both signed Quant render journeys · base bd66796a

A 157-member notice bundle now includes the missing MIT copyright and permission header from CPython hash sources. Updated source pin, product SBOM, attribution register and generated archive.

## P06-27 · Match native Quant capture paths and verify PNG headers, dimensions and hashes · base dec202fa

Corrected the omitted native- prefix in the CI check. Added explicit stale and migration columns to all 22 rows and documented the isolated precommit stop.

## 2026-12-22 · P06-27 · 355b1bad · current decision

Last product Dart and regression source bd66796acea5a62c94f03983ac8fcf49f22176c3 passed all five workflows. Release input revision dec202fa5718e830f0dc56994003f5c305ae1889 updates the product notice pin, bundle and SBOM. Its storage job failed after the tests because the capture check omitted native-. The follow-up 355b1badeccefe503fb34e114a2f63e12e7ab27c changes only the recovery workflow and documentation. Do not treat any documentation commit as a binary qualification.

Chart templates, Replay slots and drawing confirmations reject stale copies. Study styles reject partial decode and recheck inherited values. Scout refreshes a validated witness before edits. Preview cold returns no longer launch on failed persistence. The Android default plugin checks commit results and blocks its uncertain process cache. See [matrix](evidence/P06-27-CONSUMERS.md).
