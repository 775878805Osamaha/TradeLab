# PERFORMANCE

## 2026-12-26 · EP40 · numerical, broker and research checkpoint

Reuse the confirmed replay widget while a page is unchanged. The 512-row broker plot clips drawing to the visible range. No mobile GPU time, sustained heat, network latency or frame percentiles are claimed.

## 2026-12-26 · EP40 · parallel source and validation

948d805 measured 1200 synthetic movement and 420 price transform cases. Host batches of 512 transforms took 32/152/281 µs at p50/p95/p99. A 326 logical pixel plot had 0 focal drift in two scripted pointer cases. No device frame times or competitor latency were captured.

## 2026-12-26 · EP40 · source and evidence checkpoint

Mobile session response bodies now have a six-second total budget. Early renewal targets 30 seconds before expiry on grants of at least 60 seconds. These limits are not benchmarks. The Android frame-time comparison is open.

## 2026-12-26 · Phase 06 · EP40 source candidate

New source caps Android proofs at 8 certificates and 24576 DER bytes, pages at 128 candles and catalog at 20000. Backoff before a proof is 1/2/4 s. No benchmark or hosted cost result. Measure per-ticket Redis reads, data age and frames on device. [System evidence and estimates](evidence/EP40-SYSTEMS.md)

## 2026-12-25 · P06-25 · Provider and CI evidence

Linux Chan reader, 1,440 public 3m bars, median of five warm runs, 327.43 ms before and 28.31 ms after. All states matched. Loopback foreground reconnect 25,015 ms. No phone timing. [Verified scope](evidence/EP39-FEASIBILITY.md)

## 2026-12-25 · P06-25 · Installation decision and split Preview

A split-port fixture exercised ten lease reads and seven identity requests from begin through proof, excluding bootstrap issuance and custody. No throughput claim. Incremental Chan was checked on 1,440 historical bars. No Android latency measured. [Decision and evidence](evidence/EP39-FEASIBILITY.md)

## 2026-12-25 · P06-25 · Verified virtual return

CI 8bee5306 · 25012 ms until synthetic foreground retirement, two runs and 17 fixture reads. No estimate of user-specific Redis quota or broker performance. [Evidence](evidence/EP39-RESUME.md)

## 2026-12-25 · P06-25 · Browser navigation under CSP

418cf37f loopback quote reconnect after 25011 ms and one resumed frame, then policy closure 1008. No broker measurement. [Evidence](evidence/EP39-RESUME.md)

## 2026-12-25 · P06-25 · Resume expiry guard

Hosted boundary check passed before and during the 60 s margin. Prior 63891482 synthetic reconnect at 25018 ms involved no broker. No performance inference for Samsung. [Evidence](evidence/EP39-RESUME.md)

## 2026-12-25 · P06-25 · Private session recovery

Two separate Preview deployments exercised encrypted storage without process memory reuse. The 1600 ms synthetic lease expired while the longer record was readable. No phone or provider latency claim. [Evidence](evidence/EP39-RESUME.md)

## 2026-12-25 · P06-25 · CI checkpoint

0f080557 · 25012 ms to code 1012 on GitHub Linux, 25023 ms locally. Two synthetic frames and 17 fixture reads per run. Code 1008 after revocation. No claim of 300-second continuity. [Evidence](evidence/EP39-BOOTSTRAP.md#ci-at-0f080557)

## 2026-12-25 · P06-25 · Ambiguous registration response

Default foreground lifetime exercised on Linux without timer acceleration. 25023 ms to close, 500 ms backoff, two synthetic frames across two connections. 17 fixture ticket reads including final denial. No hosted volume extrapolation. [Evidence](evidence/EP39-BOOTSTRAP.md)

## 2026-12-25 · P06-25 · Private enrollment gate

Bound the initial proof to the earliest verified deadline (maximum 120 seconds). The delayed registration case leaves only 1 second after 119 seconds. No device latency measurement or long-running market stream. [Evidence](evidence/EP39-BOOTSTRAP.md)

## 2026-12-25 · P06-25 · Identity stages

128fef52 · Hosted ACL evidence unchanged. CI 51797996435 verified SSO for all five previews, 220 gateway tests passed, zero skipped. Browser run 51797996490 passed five UI checks then failed before roundtrip because resolve() invoked redis-check-rdb. Preserve redis-server argv[0] and require the entire virtual ceremony on rerun.

Synthetic TTLs: negative SET NX EX 5s, challenge 30s, expiry witness 1.8s and run marker 300s. Short-lived operator probe excluded from stable bundle.

## 2026-12-25 · P06-25 · Hosted conditional writes

Proof TTLs 1.5s for expiry, 5s for external NX probes, up to 180s for synthetic leases and 300s for a run marker. No sustained load or quote latency measurement.

## 2026-12-25 · P06-25 · Hosted GET boundary

P06-25 · Protected Preview dpl_EXB4KeuDMqfbAYpRBPDTf5Jw4bcV from 7b36451a. Replacement ACL identity enabled with GET only on tl-preview:ep39-b:demo-view-vault:* and no channels. Previous identity OFF, credential still registered. Sensitive replacement scoped to Preview only. Production deployment unchanged. Hosted Upstash get_scope_verified: one random null inside and three explicit NOPERM outside. Memory lease check true. Readiness 503 disabled, quotes 426 disabled, provider not checked. Prior 7b36451a CI 9 workflows successful including 51789485039 (217 passed, zero skipped, loopback Redis). No hosted write, script or OAuth evidence. Keep old identity disabled. Before enabling hosted persistence, qualify conditional writes and TTL on synthetic isolated keys only. Require separate write authorization. No EVAL or financial access. Operator authority, account proof and enrollment still blocked.

## 2026-12-25 · P06-25 · Restricted runtime candidate

25s stream ceiling, 45s default ticket, 60s maximum. EP39 retries the same grant three times. Continuous renewal and 300s recovery unproven.

## 2026-12-24 · P06-25 · Read isolation

Managed Vercel REPL PING returned PONG, ACL command denied. Provider UI confirms Preview user off and GET only on the dedicated prefix. Owner confirmed empty password list. No repeat rotation. Production runtime and former-token rejection remain unproven. c319b9cf five workflows successful. Gateway 208 passed, 5 skipped. Desk integration 100 passed, 3 skipped. New read-scope tests 9/9 locally. Protected dpl_FtLcb4BqB8kFSy43DjD3WTtRPTqT reported leaseMemoryCheck true and storage not_configured before staging Preview-only origin and storage mode. No restricted token present. Provision scoped GET credential through private handoff only. Verify not_configured changes to get_scope_verified on a fresh protected Preview. Do not assume write or Lua isolation. Check provider revocation and request separate permission for Production runtime instrumentation.

## 2026-12-24 · P06-25 / P06-16 · Preview and portfolio

Five Production env-variable-rotated events at 19:30:05 UTC precede the live deployment by 25 seconds. No direct proof of rejection or runtime Redis use. Unchanged Preview-only vault variable. Protected Preview dpl_CPCaCd6H3vm8Q21JCceia48oQchW routes quotes to a separate closed Node server. Packaging adjusts relative imports for the gateway root. Preview health returned leaseMemoryCheck=true (synthetic AES-GCM reopen, revocation, simulated expiry, corrupt write refused), readiness 503 disabled and quotes GET 426 disabled. No real Redis restart, provider, WS 101, enrollment or device claim. Linux targeted Node 43 pass / 1 skipped, portfolio 14 pass / 2 skipped. Desk runtime requires CI dependencies. Equal-weight development diagnostics now attribute deepest drawdown to sleeves and track recovery separately in training and evaluation. Desk runtime opt-in --portfolio-risk-attribution requires --portfolio-benchmark-only. No approval or execution authority. Verify provider invalidation independently. Production has no active private Redis probe. Check scoped ACL after rotation, bind only dedicated Preview credentials, prove prefix isolation before writes. Require independent device and Demo evidence before enrollment. Do not promote this Preview.

## 2026-12-24 · P06-25 · Redis rotation

Managed Redis rotation recorded and applied at 19:30:05 UTC. One Production project on Free. Five integration variable timestamps advanced. Preview vault key timestamp unchanged. Redeployed the same Production source, all 17 source IDs matched. Vercel dialog also reported unchanged secrets. Reload and resource metadata confirmed rotation completion. Managed browser read zero keys. Public probe job 159664356682 matched baseline (owner 404, legacy disabled accounts, EP39 asset link match). No direct old-token rejection or new runtime Redis authentication proof. No OAuth. Verify revocation and runtime Redis access through private operator checks without publishing credentials. Preview user disabled per owner. Reissue only scoped access and test read isolation before writes. Keep enrollment and OAuth closed.

## 2026-12-24 · P06-25 · Preview B key

Preview B sensitive key created in project Preview scope (all branches). First backup attempt inactive. Use encrypted backup 02 only. No Production changes, Redis binding or OAuth. Protected diagnostic deployment dpl_Aq3RKyFLTnH1t5nZLzTkPfsgNhrr based on 24bf2c6f with temporary health instrumentation and adjusted imports returned 200 with matching key digest and AES-GCM round trip, readiness 503 disabled. Storage and provider unchecked. Linux bash helper 3/3 (fixture recovery, wrong digest and unrelated key rejected). Owner-provided Galaxy S20 Termux evidence shows script checksum OK and PREVIEW B RESTORE PASS for backup 02. Verified key recovery only. No hosted session, phone attestation or Demo ownership proven. Check existing free Upstash ACL support and restrict REST access to tl-preview:ep39-b:demo-view-vault:* before testing isolation, Lua and expiry. Do not use Production tokens. Keep OAuth and enrollment disabled. Production owner route 404 unresolved. Keep enrollment and connection off.

## 2026-12-24 · P06-25 · Shared free Redis

No hosted measurements. Local security fixture only.

## 2026-12-24 · P06-25 · Preview vault B

211 gateway checks in 2.979 seconds on Linux. No phone or network benchmark.

## 2026-12-23 · P06-25 · Hosted routing audit

Production lacks owner-connect rewrite. New protected Preview routing health 200, anonymous 302, owner readiness intentionally 503. No live session, phone enrollment or provider access. [Deployment evidence and EP39 matrix](evidence/EP39-DEPLOYMENT-AUDIT.md)

## 2026-12-23 · P06-25 · Existing authorization review

Linux gateway 209 cases in 3.341 seconds. No phone or hosted latency measured.

## 2026-12-23 · P06-23 · Superseding archive correction

7a6ef3db changed a pinned runtime member. Restored research_model_adapters.py byte-for-byte to b80486f9 (blob a2d1d6e4). Only opt-in host WorkerBudget uses the one-second busy limit on all its connections. Existing CLI and EP39 keep 50 ms and can deny under contention. No baseline or signer changes. Linux adapters and router 12/12, host contention 40 repetitions plus five eight-process trials. Original concurrency assertion retained.

## 2026-12-23 · P06-23 · Concurrent budget reservations

Reservation lock wait can reach one second. Router checks time left before invoking a provider. This is not a hard end-to-end latency bound.

## 2026-12-23 · P06-25 · Registration admission checkpoint

Linux gateway node --test with isolated Redis took 3.179 s for 206 cases. Depth/recovery subset took 3.185 s for 56 cases. No S20 measurements or new replay throughput claims.

[Evidence, release gates and rollback](evidence/EP39-ENROLLMENT-ONLY.md)

## 2026-12-23 · P06-25 · Private first enrollment

Owner reports no previous TradeLab passkey. Private browser adapter 33251e51 and offline Chromium run 51398464792 passed 5 synthetic scenarios with a virtual authenticator and simulated registrar. No endpoint deployed, no user credential registered. Production owner readiness remains blocked before OAuth. Separate Phase 05 checks pending at capture.

Obtain owner consent for protected first enrollment only. Bind operator, installation and approved view-only DEMO account independently before the private registrar can issue options. Verify no prior record; never overwrite. Production change and OAuth need distinct approvals.

### Previous checkpoint

## 2026-12-23 · P06-25 · Gateway suite passed with Redis, live account still blocked

Production dpl_Eu5KwNEei22QCnkdsU5PR8YMVmiM unchanged. Probe 51395262951 owner-connect/readiness 404, legacy disabled, public assetlinks match. Protected HTTP preview dpl_GR63NgzGJD9aeMKqj2pPhxkXKfSn is deliberately closed (503), not promotable. First Redis run 51396177008 passed all four isolated Redis fixtures but missed public XAUUSD test input. Fixed sparse checkout c98cc114. CI 51396476202 passed 5/5 routing and 206/206 gateway with Redis 7.0.15 and zero skips. Synthetic scope only. No real provider, hosted session or phone authorization. Independent depth 7cebc7a6 passed 11 local tests.

Confirm owner enrollment status. Require verified DEMO binding and browser admission, separate server keys and callback configuration, staged quote upgrade and hosted session checks before production approval. No OAuth without separate approval. EP39 retains pending return, not proven persistent active lease. No balance in inspected owner contract.

### Prior checkpoint


## 2026-12-23 · P06-25 · EP39 blocked before OAuth, closed preview routed

EP39 b80486f9 self-service GET /auth/ctrader/preview34/owner-connect/readiness returned 404 at production dpl_Eu5KwNEei22QCnkdsU5PR8YMVmiM. Public probe 51395262951 verified legacy disabled, assetlinks package and EP38 signer OK. Existing production lacks the owner routes, activation pins and four dedicated key names. Protected preview dpl_GR63NgzGJD9aeMKqj2pPhxkXKfSn returned 503 disabled, API alias 404. Initial SSO check 51395690052 rejected 302. Exact Vercel SSO return URL verified, 5/5 tests in 51395815772. No account or hosted session verified.

Do not promote the closed preview. Require operator enrollment, independent browser admission, production config and separate owner approvals before activation and reauthorization. Check Samsung return and real DEMO data separately. Balance and session restoration require client review.

### Prior checkpoint


## 2026-12-23 · P06-27 · EP39 installed

Owner confirmed EP39 installation on Galaxy S20 after Termux verified the decrypted APK digest from run 51364920687 and the Download copy passed SHA-256. Receiver f16f0d54. Installation is owner-reported. No new assembly.

Check first launch and EP38 preferences, drawings and saved sessions before edits. Verify Replay and Research separately. No uninstall, data reset or new build.

### Prior checkpoint

## 2026-12-23 · P06-27 · Termux file publication

Owner Termux trace reached publish line 73 after decrypt, APK digest and ZIP checks, then AttributeError on os.link. Updated offline receive39.py only (SHA256 cfc2f95152aa87084a5a79652b354db329ae8b55030d2f7597cb2b2bab39fa78) to exclusive private copy, fsync and digest recheck. Local synthetic receiver tests 7/7. Same sealed artifact 17677979610. No build.

Retry verified receiver on phone, confirm final hash and in-place update. No uninstall, key changes or new assembly.

### Prior checkpoint

## 2026-12-23 · P06-27 · EP39 replacement signed and sealed, phone verification pending

51364920687 job 158694523140 SUCCESS. Request d3e03e1f, product b80486f9cf147aefc411a05a4ff90e6ac213d627. One replacement assembly. EP38 signer, com.tradelab.integratedpreview.ctrader 592001 ARM64, both Binder services, 12 ELF entries including libdartjni, 135 project files and 52 extensions verified. APK 70448642 bytes SHA256 31dbd614fbd379663e23ece35dc89ed536f2e0b8ce48ee32e0f3ea2636784591. Downloaded artifact 17677979610 ZIP 529f32aea160993aa99a91ac8d1d6aa8341ca019cd77e90373dcae224efcd67a, only CMS caf309f18582adfe6fe5591b2b6b493137adddce64cb36b372b437405737d04d. Recomputed manifest f16c43dbf1568362226a29a6b62f933725c2204a24d8ba2f6ef8dcc5e2b97c41 against receiver certificate. OpenSSL CMS parsing passed. No private key or plaintext uploaded. Isolated depth 09e87ae1 outside EP39.

[Evidence](https://github.com/775878805Osamaha/TradeLab/actions/runs/51364920687/job/158694523140)

No further build authorized. Owner to decrypt locally and verify APK digest before in-place update from 582001. Confirm EP38 settings, Keystore recovery, offline Replay and Research on Samsung. Keep cTrader read only.

### Historical checkpoints


## 2026-12-23 · P06-27 · One replacement authorized and queued for protected review

d3e03e1ff3475d214be567562ffce1a6eab234d6 pins product b80486f9, tree 3e7b343b72d603da29f6a750fb78aed0d5aedba6. Patch 337b7ae3 applied to an isolated verifier, sender and adapter digests checked. Local inventory 5/5, request gate 3/3, receiver 6/6. Inert CMS roundtrip and 12 negatives passed. Reference recipient accepted. Prior assembly 51188614118 consumed. Replacement 51364920687 waiting for protected reviewer at checkpoint.

[Evidence](https://github.com/775878805Osamaha/TradeLab/actions/runs/51364920687/job/158694523140)

Monitor only 51364920687. Require live gate, signed contents, CMS and manifest verification. No additional assembly authorized.

### Historical checkpoints


## 2026-12-23 · P06-27 · JNI provenance confirmed, replacement assembly requires owner approval

Run 51188614118 signed one APK. EP38 signer, package 592001 and Binder declarations passed. Handoff rejected libdartjni.so before sealing, zero artifacts. [Native-only proof](https://github.com/775878805Osamaha/TradeLab/actions/runs/51201471789) independently reproduced identical ARM64 bytes from locked jni 1.3.0. Verifier delta 337b7ae397672c16b02de455ccc67f2cec20dad5 in docs/engineering/evidence/ep39-jni-51188614118. Original rejection reproduced. Patched hash inventory replay 5/5 local. No second APK.

[Evidence](https://github.com/775878805Osamaha/TradeLab/actions/runs/51188614118/job/158101575594)

Wait for explicit authorization for one replacement assembly. Bind the tested verifier delta to an isolated copy in the sealing step, confirm imported module hash and retain all checks. Product b80486f9 unchanged. Verify complete signed runtime and encrypted artifact before delivery.

### Historical checkpoints


## 2026-12-23 · P06-27 · One assembly consumed, handoff blocked on JNI inventory

51188614118 job 158101575594 completed a single assembly. EP38 signer, package/592001 identity, zipalign, notices and both Binder declarations passed before ep39_delivery.py:94 rejected the extra ARM64 libdartjni.so (448c9ee0d9d4ed6df9863512e3e0dff4e5f2664e50c6cb5e4a03664fb2fe4a1b). All eight MATCH records agree with APK ELF hashes. No completed runtime attestation, final APK hash, encryption or artifact. Upload skipped. Source b80486f9 unchanged.

[Evidence](https://github.com/775878805Osamaha/TradeLab/actions/runs/51188614118/job/158101575594)

Track native-only proof 51201471789. Test a narrow verifier change. New owner authorization required before any additional APK. Do not rerun 51188614118.

### Historical checkpoints


## 2026-12-23 · P06-27 · Protected recipient verified, one build job active

Job 158101575594 passed both recipient checks, immutable source b80486f9, native pins, SDK, storage and guarded host checks. Assembly step entered. Treat authorization as reserved. No delivered APK or signing attestation claimed at this checkpoint. Independent depth fix f894e6ab remains isolated.

[Evidence](https://github.com/775878805Osamaha/TradeLab/actions/runs/51188614118/job/158101575594)

Monitor 51188614118 only. Verify assembly marker, EP38 signer, package, manifest and sealed output. Do not dispatch another build.

### Historical checkpoints


## 2026-12-23 · P06-27 · Recipient environment corrected by owner, protected review pending

51163521552 stopped on empty recipient input before checkout, build or signing. Zero artifacts. Owner reports both inputs in ctrader-signing. Rebound the previous-head guard to bb895155 without changing the qualified product b80486f9 or signing permissions. Local gate tests 3/3. Job 158101575594 waiting for reviewer. Environment pin and APK unverified. Isolated depth work 088039dc is outside EP39.

[Actions](https://github.com/775878805Osamaha/TradeLab/actions/runs/51188614118) · 7219d90a5ad73df64de442804b30ee39111fc46e

Review only 51188614118. Verify the pin before the single assembly, then verify signer, APK contents, hashes and sealed artifact. Never rerun assembly. Samsung upgrade follows delivery.

### Historical checkpoints


## 2026-12-22 · P06-27 · Owner job failure reproduced, credential-free regression suite passed

Native reproduction only. No new device benchmark.

Use only [51163521552](https://github.com/775878805Osamaha/TradeLab/actions/runs/51163521552). Confirm exact EP39_RECIPIENT_PEM under the existing ctrader-signing environment. Await the required GitHub reviewer. Never rerun assembly. After approval check RECIPIENT_PIN_AND_SOURCE_MATCH, package 592001, EP38 signer, APK and manifest SHA-256 and encrypted artifact. No signed APK or device upgrade yet.

### Prior checkpoint


## 2026-12-22 · P06-27 · Empty recipient blocked the first job before assembly, corrected review pending

Native reproduction only. No new device benchmark.

Use only [51163521552](https://github.com/775878805Osamaha/TradeLab/actions/runs/51163521552). Confirm exact EP39_RECIPIENT_PEM under the existing ctrader-signing environment. Await the required GitHub reviewer. Never rerun assembly. After approval check RECIPIENT_PIN_AND_SOURCE_MATCH, package 592001, EP38 signer, APK and manifest SHA-256 and encrypted artifact. No signed APK or device upgrade yet.

### Prior checkpoint


## 2026-12-22 · P06-27 · Offline receiver tested, protected review pending

Native reproduction only. No new device benchmark.

Set EP39_RECIPIENT_PEM to the proven public certificate only in ctrader-signing before GitHub review of [51161459818](https://github.com/775878805Osamaha/TradeLab/actions/runs/51161459818). Check this run first. Do not repeat assembly. Require APK_SHA256, MANIFEST_SHA256 and CMS_SHA256 and retrieve ciphertext within one day. Samsung upgrade remains post-install.

### Prior checkpoint


## 2026-12-22 · P06-27 · One approved request waiting for protected review

Native reproduction only. No new device benchmark.

Set EP39_RECIPIENT_PEM to the proven public certificate only in ctrader-signing before GitHub review of [51161459818](https://github.com/775878805Osamaha/TradeLab/actions/runs/51161459818). Check this run first. Do not repeat assembly. Require APK_SHA256, MANIFEST_SHA256 and CMS_SHA256 and retrieve ciphertext within one day. Samsung upgrade remains post-install.

### Prior checkpoint


## 2026-12-22 · P06-27 · [Private build decision](evidence/recipient-v2/DECISION.md)

No new performance measurement. Historical 638 anchors and 4,170 transitions are Linux evidence only.

### Earlier checkpoints (historical)


## P06-27 · [Offline recipient review](evidence/recipient-v2/OFFLINE.md) · dc968257

The Linux socket restriction test provides no latency or Android performance measurement.

## P06-27 · Termux enrollment approved for testing only

No phone timing or new Replay measurement.

## 2026-12-22 · P06-27 · recipient transition

No new performance measurements. Prior Linux IPC evidence unchanged.



## 2026-12-22 · P06-27 · b80486f9 · current

Phase 05B job 157708236345 · synthetic Linux IPC only. 638 authenticated anchors and 4170 independent frames, p50 1.343 ms, p95 1.656 ms, p99 1.708 ms. Cold 6000 seek 191.628 ms, peak worker 65872 KiB. Not a Samsung benchmark.


## 2026-12-22 · P06-27 · Serialize watchlist ownership and close pinned-report read recovery · prior 656f0d28

No new timing claim. Keep host IPC separate from Samsung.


## 2026-12-22 · P06-27 · Bind 144 private distribution decisions and complete the embedded Expat notices · prior c2431573

379d9e86 Linux synthetic IPC only. 638 anchors and 4170 frames, p50 1.221 ms, p95 1.571 ms, p99 1.692 ms, peak 66204 KiB. Pine skipped four, supplemental skipped one.


## 2026-12-22 · P06-27 · Gate a one-time protected public certificate comparison without a build · prior 379d9e86

No new timing claim. Keep host IPC separate from Samsung.


## 2026-12-22 · P06-27 · Protect risk, forward and chart history from stale or unreadable records · prior 88e6c663

No new timing claim. Keep host IPC separate from Samsung.


Archived b89a5b33 Integration.md reports separate Linux GitHub IPC p99 1.893 ms, cold 248.762 ms. Do not combine with previous 19.27 ms series or claim handset performance. Recheck identical fixture before comparison.

2026-12-21 · P06-12 · fixed synthetic fixture only. Linux CPython 3.12.16 on the session host, 11,481 source rows, PRNG 34. TRADELAB_TEST_FULL_SYNTHETIC_IPC=1 python -m unittest -v replay_lab.test_full_context_ipc from quant_lab. Cold seek cursor 6000 342.99 ms. Indexed nearest-rank p50 1.957 ms, p95 3.345 ms, p99 5.382 ms, max 26.339 ms, 0 requests ≥1 second. Worker VmHWM 58,684 KiB sampled before repair. 638 anchors, 4,170 projections, 24 packs, 524,159 bytes. [Raw test output](evidence/replay-ipc-linux.txt).

GitHub [8f2feca5 Python job](https://github.com/775878805Osamaha/TradeLab/actions/runs/50687823833/job/156407863083) cold 332.635 ms, p99 2.138 ms, max 2.520 ms. Separate host from local. Variation from historical 1.893 ms warrants repeated same-runner samples before inferring regression. No Android measurements.

[GitHub Linux 6af49ffd](https://github.com/775878805Osamaha/TradeLab/actions/runs/50689052328/job/156411764220) opt-in worker, 4170 seeks, 638 authenticated anchors, 24 packs, 524159 bytes. Nearest rank ms p50 1.368, p95 1.687, p99 1.735, max 2.280, cold 192.303, 0 ≥1 s, worker VmHWM 65908 KiB. CI runner sampling is variable. Slower p99 on the prior run was not repeated here. No code speedup claim.

[Phase 06 math](https://github.com/775878805Osamaha/TradeLab/actions/runs/50689052335/job/156411764091) synthetic Linux hourly input. 10000 candles, 10 TA-Lib series matched. 64 Kalman endpoints, maximum absolute error 4.405364961712621e-13. 4 Pine studies × 6 sources × 800 bars with 18 prefixes per study. The four overlap the numerical suite. Do not sum the counts or infer complete TradingView parity.

[Linux push worker](https://github.com/775878805Osamaha/TradeLab/actions/runs/50690682284/job/156417020929) cb7cabbd4c73b0d8e3ebb288968a70eeea4d0d4a · 4170 indexed requests, 638 anchors, p50 0.948 ms, p95 1.222 ms, p99 1.465 ms, max 3.580 ms, zero at least one second. Cold 159.099 ms. Worker VmHWM 65992 KiB. Same fixture, different host scheduling, no device or speedup claim.

[Final PR Linux IPC](https://github.com/775878805Osamaha/TradeLab/actions/runs/50692404604/job/156422444061) · 4170 projections, 638 anchors. p50 1.454 ms, p95 1.883 ms, p99 2.003 ms, maximum 2.646 ms, cold 203.264 ms, worker peak 65916 KiB. Zero indexed requests ≥1 s. Synthetic process, no handset measurement.


## 2026-12-21 · Phase 06

[2dd2452d](https://github.com/775878805Osamaha/TradeLab/actions/runs/50693829838/job/156426959303) → [aad482b7](https://github.com/775878805Osamaha/TradeLab/actions/runs/50695563629/job/156432414591) · Linux synthetic process IPC, 638 anchors and 4170 projections each. p50 1.810 → 1.818 ms, p95 2.323 → 2.337 ms, p99 2.389 → 2.403 ms (+0.014 ms), max 2.968 → 2.959 ms, cold 344.753 → 345.215 ms, worker peak 66004 → 66144 KiB, zero ≥1s. Same CI method, physical runner equivalence unknown. No end-to-end or Samsung inference.

[Six local controls](evidence/ipc-controls.json) using TRADELAB_TEST_FULL_SYNTHETIC_IPC=1 and FullContextIpcTests.test_full_index_4170_projections_corruption_and_repair on unchanged IPC code. Three initial p99 values 5.329, 5.245, 5.420 ms, later 4.124, 3.815, 3.796 ms. Host variance prevents attributing a speedup.


## Phase 06 · 2026-12-21 · Recovery checks

[a45520c1 Linux IPC](https://github.com/775878805Osamaha/TradeLab/actions/runs/50696851729/job/156436534658) · 638 anchors, 4170 projections. p50 1.826 ms, p95 2.344 ms, p99 2.413 ms, max 8.203 ms, cold 342.743 ms, worker peak 65956 KiB. Zero indexed ≥1 s.


## 2026-12-21 · 67cc9276 and next batch

[67cc9276](https://github.com/775878805Osamaha/TradeLab/actions/runs/50698409134/job/156441445424) synthetic Linux IPC · 638 anchors, 4170 independent projections, p50 1.208 ms, p95 1.581 ms, p99 1.768 ms, max 2.181 ms, cold 223.511 ms, worker peak 66268 KiB. Zero indexed ≥1 s. Different runners and unchanged Replay implementation preclude a speedup claim.


## 2026-12-21 · 517cc527

[517cc527 Linux synthetic IPC](https://github.com/775878805Osamaha/TradeLab/actions/runs/50699934200/job/156446210975) · 638/638 anchors, 4170/4170 projections, p50 1.270 ms, p95 1.659 ms, p99 1.841 ms, maximum 2.351 ms, cold 229.688 ms, worker peak 66244 KiB. No indexed request ≥1 s.

[Five reports](evidence/linux-ipc-runs.json) · ubuntu-26.04 image 20261214.36.1, CPython 3.12.16, TRADELAB_TEST_FULL_SYNTHETIC_IPC=1. Unchanged quant_lab sources and fixture. p99 series 2.389, 2.403, 2.413, 1.768, 1.841 ms. The nearest repeat differs by 0.014 ms. Exact value not reproduced. No controlled CPU affinity, hardware identity or device interaction timing.


## Phase 06 · 2026-12-21

No IPC worker or fixture changes. Compare CI on current HEAD before drawing conclusions.


## Phase 06 · 2026-12-21

[6175932c](https://github.com/775878805Osamaha/TradeLab/actions/runs/50787829809/job/156730260032) · same synthetic process test, ubuntu-26.04 image 20261214.36.1 and CPython 3.12.16. 638 anchors, 4170 projections. p50 1.359 ms, p95 1.672 ms, p99 1.720 ms, cold 188.530 ms, peak 65960 KiB, zero ≥1 s. Linux only.


## Phase 06 · 2026-12-21

632397af · Same synthetic IPC fixture and Linux image as 6175932c. Push job 156738036789 p99 1.785 ms, PR job 156738068341 p99 2.402 ms. Same source spread 0.617 ms. Nearest difference to 2.389 ms is 0.013 ms. Both 638/4170, no requests ≥1 s. Cold 191.082 and 341.906 ms. Host CPU not fixed. [Raw extracts](evidence/632397af-results.txt).


## Phase 06 · 2026-12-21

084bff1e · [156744343549](https://github.com/775878805Osamaha/TradeLab/actions/runs/50792019252/job/156744343549). Same Linux fixture, p50 1.824 ms, p95 2.341 ms, p99 2.439 ms, cold 341.188 ms, peak 66168 KiB, 638 anchors, 4170 projections. No indexed requests ≥1s. This is process IPC only. Drag preview uses the existing closed-candle prefix without per-move worker seeks.


## Phase 06 · 2026-12-21

0dd7bd84 · [job 156751325759](https://github.com/775878805Osamaha/TradeLab/actions/runs/50794067307/job/156751325759) · Linux synthetic IPC p50 1.823 ms, p95 2.341 ms, p99 2.419 ms, cold 345.986 ms, worker peak 66152 KiB. Zero ≥1s, 638/638 anchors and 4170/4170 projections. Five p99 samples since f9fee9a4 span 1.720 to 2.439 ms with median 2.402 ms. No exact reproduction of 2.389 ms. No chart touch or device latency inference.


## Phase 06 · 2026-12-21

6aed09a7 · same Linux IPC sample p99 2.362 ms, cold 298.286 ms, 638 anchors, 4170 frames. Flutter preflight failed independently.


## Phase 06 · 2026-12-21

95a47248 · job 156762499247, same Linux image and Python version. IPC p50 1.003 ms, p95 1.269 ms, p99 1.322 ms, cold 173.267 ms, 66048 KiB, zero ≥1s. Seven samples including both 632397af events span 1.322–2.439 ms. The source worker is unchanged. CPU identity and contention are uncontrolled. No causal speedup claim.


## Phase 06 · 2026-12-21

bf033203 Linux IPC p50 1.797 ms, p95 2.302 ms, p99 2.368 ms, cold 345.048 ms, peak 66156 KiB. Cross-market lookup scans the closed prefix once per switch.


## Phase 06 · 2026-12-21

db553177 · Linux Ubuntu 26.04 image 20261214.36.1 Python 3.12.16. 638 anchors, 4170 projections. IPC p50 1.010 ms, p95 1.277 ms, p99 1.380 ms, cold 169.923 ms, worker peak 65948 KiB. No indexed request ≥1s. UI and device performance separate.


## Phase 06 · 2026-12-21

Local synthetic 20k depth updates, 1k levels/side. Same quote digest all 6 trials, wall 0.368–0.516s before and 0.304–0.461s after. RSS 30080 KiB. No speed claim or UI timing. [Log](evidence/spot-depth-and-stdlib.txt).

## Phase 06 · 2026-12-21 · P06-27 / P06-26 / P06-29 / P06-08

Prior 638 anchors, 4170 transitions and 896 comparisons remain scoped to prior receipts. No new handset or speed assertion. 68 to 52 resolved Maven coordinates is inventory only.

## 3078181d · 2026-12-21

Three paired Linux runs of 20000 contiguous synthetic updates, 1000 levels each side, quote on every update, 20 levels sampled every 100, 120 retained. Identical quote digest over six trials. Prior 0.324–0.353 s, updated 0.273–0.356 s. No speedup claim. Host Replay log reports 638 authenticated anchors, 4170 synthetic frames, 24 packs, 524159 bytes total, 28341 largest. No Samsung measurement.

## P06-26/27 · profile source

No new timing claim. Offline resolution checks reproducibility, not chart speed.

## 55e067d5 · graph verified and product integration pending

Depth session capped at 120 frames and heatmap window at 24. These are implementation bounds. No Samsung timing collected.

## 884ff862 · investigation and correction

Comparing reviewed runtime hashes uses existing JSON receipts. No mobile benchmark.

## b94a48ad · product verified, binary inventory submitted

Linux synthetic Replay run reported 24 packs totaling 524159 bytes, largest 28341. No new Samsung latency measurement. Depth retention is bounded to 120 frames, displaying up to 24 fresh samples per level. No sustained-stream benchmark yet.

## P06-27 · separate resolution and signing inspection

No performance conclusions from failed configuration.

## P06-27 · external artifact identity

[02842445](https://github.com/775878805Osamaha/TradeLab/actions/runs/50846726374) ARM64 passed. External inventory rejected an unknown or repeated coordinate. Record each reference and require identical file paths on repetition. Reject unknown coordinates and conflicting files. No APK or signing. Diagnosis pending CI.

## 5d10ac38 · verified external files

48 external archives total 58,713,747 bytes on the CI runner. This is neither APK size nor phone memory. No device benchmark.

## 053b2566 · distribution follow-up

Local network diagnostic only. Binance first window 20034ms, Hyperliquid 20006ms. No device claim.

## e357e929 · source evidence and private rehearsal

[Public probe](evidence/e357e929-public-depth.json) · Binance 19 frames in 20029 ms and 19 in 20002 ms after forced reconnect. Hyperliquid 2 in 20002 ms, unqualified. Receipt and availability times distinct. No inferred exchange timestamp for Binance. Linux only.

## 602932ee · owner binding and disclosure

Second Linux observation Binance 20 and 20 frames over 20027 and 20001 ms. Hyperliquid 2 frames in 20002 ms, unqualified. No handset measurement.

## P06-27 and P06-29 · isolated candidate and public depth

Local public BTCUSDT diff-depth sampled 21 and 22 complete frames with availability spans 20138 and 20939 ms. Two 20 s targets at nominal 1 Hz with a deliberate disconnect give multiple sequence boundaries and a fresh bootstrap. Last read may cross the target. No Samsung or endurance result.

## EP39 · third-party terms and freshness

Binance public partial depth 20+20 observations on c4e28fe3. Hyperliquid two observations only. The 4 s silence limit and 30 s stability interval are policy values, not measurements. No device performance inferred.

## 7ada313d · source verification

CI completion records source validation only. No new phone timing or memory result.

## P06-27 · storage isolation and chart evidence

Bounded 100-candle evidence now includes the last eligible indicator row only. No new Samsung latency or memory measurement.

## P06-27 · version fields and distribution evidence

No Samsung measurements. Pending preference writes are unlinked when completed.

## d0037628 · source qualification

No new device benchmark. JDK and Flutter CI durations are excluded from phone measurements.

## P06-27 / 26 / 29 · disposable Android storage and stale connection guard

12 s is a defensive limit for a stalled opener, 250 ms is the chart validity check interval. Neither is a latency measurement. No new device measurements.

## P06-29 gate depth lifecycle and P06-27 recover Android probe · dc7848cd baseline

125 synthetic IDs for 120-frame eviction. No mobile performance claim.

## P06-29 use Flutter workspace dependency resolution for depth tests · b0dc6bce baseline

No timing result from setup failure.

## P06-26 validate outer archive paths and record ART and DOM evidence · 97db091e baseline

120 frames retained across 125 IDs and duplicates. No benchmark.

## P06-29 preserve manual depth retry across foreground transitions · a070fbf5 baseline

Two synthetic pause cycles per refusal kind. No measured S20 timings.

## P06-01 reuse witnessed Footprint prefixes and fix P06-29 test imports · d2b54000 baseline

Same-index reads reuse totals. Adjacent forward movement adds one interval after a continuity check. Backward seeks recompute. One prefix retained. No wall-clock claim.

## P06-12 reject off-grid and pre-archive Replay comparisons · 8aef2619 baseline

One retained prefix. Synthetic cursor totals passed without claiming latency improvement.

## P06-27 reconcile dependency, notice and shaded runtime evidence · ea3e9555 baseline

Replay correctness only, no physical measurements.

## P06-23 exercise the provider policy test with a local research worker · c68caf80 baseline

ea3e9555 hosted synthetic IPC 05B/05C: 4170 frames each, 638 anchors, p50 1.375/1.839 ms and p95 1.692/2.360 ms. No Samsung extrapolation.

## Phase 06 recovery · 2026-12-22 · through 2441ca3f

Host-only IPC results above use synthetic frames. No device latency, RAM or endurance measurement.

## P06-27 · Launch approved isolated app-context qualification · base 97568d5a

No physical Samsung measurements. Host and emulator timings excluded from device acceptance.

## P06-23 · Expire stale model catalogs and test delayed policy and plan replies · base e2399bf2

No physical Samsung measurements. Host and emulator timings excluded from device acceptance.

## P06-27 · Record real application Keystore and interrupted migration results · base 052703f1

No physical Samsung measurements. Host and emulator timings excluded from device acceptance.

## P06-23 · Verify catalog and policy recovery and launch Android caller qualification · base 0710c8f9

No physical Samsung measurements. Host and emulator timings excluded from device acceptance.

## P06-27 · Add isolated candidate SBOM and notice verification plus source identity gate · base 6f779476

No physical Samsung measurements. Host and emulator timings excluded from device acceptance.

## P06-27 · Record Android dispatcher recovery and candidate identity evidence · base 28e1c3bd

No physical Samsung measurements. Host and emulator timings excluded from device acceptance.

## P06-27 · Stage guarded Android plugin in the generated TradeLab candidate profile · base 90319dfe

No physical Samsung measurements. Host and emulator timings excluded from device acceptance.

## P06-15 · Bind saved agent reviews to their Pine experiment, source and dataset · base 8d482c5e

No physical Samsung measurements. Host and emulator timings excluded from device acceptance.

## P06-15 · Restore single agent screen declaration and repair digest predicate · base b40fa6b0

No physical Samsung measurements. Host and emulator timings excluded from device acceptance.

## P06-27 · Protect saved watchlists and risk reviews on storage faults · base acda7da5

No physical Samsung measurements. Host and emulator timings excluded from device acceptance.

## P06-25 · Protect pending read-only authorization across storage faults · base d57f91ab

No physical Samsung measurements. Host and emulator timings excluded from device acceptance.

## P06-27 · Compile all guarded Java plugin sources against the Flutter profile embedding · base 8b7cd820

No physical Samsung measurements. Host and emulator timings excluded from device acceptance.

## P06-27 · Protect forward diagnostic recovery and enforce warning-free guarded plugin compilation · base e332754b

No physical Samsung measurements. Host and emulator timings excluded from device acceptance.

## P06-27 · Recover rate-limited Kotlin fetch with identical pinned Maven mirror · base a1cdfe00

No physical Samsung measurements. Host and emulator timings excluded from device acceptance.

## P06-27 · Record Android probe and strict plugin compile outcomes · base 8c5f800e

No physical Samsung measurements. Host and emulator timings excluded from device acceptance.

## P06-01 · Preserve unreadable study layout during chart edits · base e651eadc

No physical Samsung measurements. Host and emulator timings excluded from device acceptance.

## P06-27 · Index storage consumers and isolate first-use tests · base 6136b641

No physical Samsung measurements. Host and emulator timings excluded from device acceptance.

## P06-01 · Release completed chart storage futures across remounts · base 669418b6

No physical Samsung measurements. Host and emulator timings excluded from device acceptance.

## P06-27 · Capture first-use results and chart recovery checks · base 305cf1f8

No physical Samsung measurements. Host and emulator timings excluded from device acceptance.

## 2026-12-22 · 305cf1f8 regression checkpoint

05C 157635868479 · synthetic Linux IPC, 4,170 requests. p50 1.391 ms, p95 1.715 ms, p99 1.902 ms, max 7.749 ms. Cold 6,000 unindexed 190.315 ms. Worker peak RSS 65,956 KiB. No device inference.

## P06-27 · Bind EP39 source, dependency lock and private verifier to guarded storage · base ab058fa7

No physical Samsung measurements. Host and emulator timings excluded from device acceptance.

## P06-01 · Protect appearance, chart viewport and drawing edits during recovery · base c3c0dc5d

No physical Samsung measurements. Host and emulator timings excluded from device acceptance.

## P06-27 · Retry only rate-limited online Gradle checks with bounded parallelism · base abb300a1

No physical Samsung measurements. Host and emulator timings excluded from device acceptance.

## P06-14 · Protect Quant report snapshots and chart interval and style memory · base 8fdfbe83

No physical Samsung measurements. Host and emulator timings excluded from device acceptance.

## P06-27 · Reconcile native and product profile gates with the guarded dependency set · base 0dfcbbf2

No physical Samsung measurements. Host and emulator timings excluded from device acceptance.

## P06-15 · Protect intent and agent timeline independently across failed reads and stale saves · base a651c9ed

No physical Samsung measurements. Host and emulator timings excluded from device acceptance.

## P06-20 · Preserve pending public history on malformed restore or stale completion · base b7b50344

No physical Samsung measurements. Host and emulator timings excluded from device acceptance.

## P06-27 · Record per-consumer storage coverage and post-integration binary evidence · base 7719c5e5

No physical Samsung measurements. Host and emulator timings excluded from device acceptance.

## P06-27 · Archive verified post-integration SBOM, attribution and regression receipts · base a2184651

7719c5e5 Linux synthetic IPC 638 anchors and 4170 frames. p50 1.499 ms, p95 1.992 ms, p99 2.101 ms, cold unindexed 267.916 ms, peak worker RSS 66096 KiB. Host metrics only.

## P06-08 · Protect chart interval and indicator favorites from stale editors · base b8e22d5b

No physical Samsung measurements. Host and emulator timings excluded from device acceptance.

## P06-08 · Record b15edf79 chart and research regression outcomes · base b15edf79

b15edf79 · Linux synthetic host job 157654091823. 638 authenticated anchors, 4,170 synthetic frames, 24 packs. Indexed p50 1.359 ms, p95 1.669 ms, p99 1.710 ms, max 2.037 ms. Cold unindexed 189.899 ms. Peak worker RSS 65,916 KiB. No phone comparison.

## 2026-12-22 · Flutter channel cc6aedda and product b15edf79

b15edf79 · Linux synthetic host job 157654091823. 638 authenticated anchors, 4,170 synthetic frames, 24 packs. Indexed p50 1.359 ms, p95 1.669 ms, p99 1.710 ms, max 2.037 ms. Cold unindexed 189.899 ms. Peak worker RSS 65,916 KiB. No phone comparison.

## P06-27 · Guard Replay checkpoints and named layouts across overlapping chart editors · base 2196fc01

No physical Samsung measurements. Host and emulator timings excluded from device acceptance.

## P06-27 · Bind cTrader pending record consumption to the exact restored device proof · base 3e3e5646

No physical Samsung measurements. Host and emulator timings excluded from device acceptance.

## P06-27 · Bind product notices and inspect staged ARM64 dependencies for both runtimes · base 18d5ec0b

No physical Samsung measurements. Host and emulator timings excluded from device acceptance.

## P06-27 · Check recipient validity, private output isolation and independent manifest digests · base a0e8f231

No physical Samsung measurements. Host and emulator timings excluded from device acceptance.

## P06-27 · Bind checked background commits, staged Android sources and distribution notices to the product SBOM · base 85f89c8f

No physical Samsung measurements. Host and emulator timings excluded from device acceptance.

## P06-01 · Protect scoped indicator edits against partial decode and concurrent updates · base 867c6876

No physical Samsung measurements. Host and emulator timings excluded from device acceptance.

## P06-01 · Recheck drawing shelf snapshots after confirmation and test remount recovery · base 9aa40634

No physical Samsung measurements. Host and emulator timings excluded from device acceptance.

## P06-27 · Fence stale Market Scout receipts, expose reload and exercise signed native reports · base 1bcff47c

9aa40634 host only · 638 anchors, 4170 frames, indexed IPC p50 1.668 ms p95 2.155 ms p99 2.494 ms peak worker 66164 KiB.

## P06-27 · Include the missing CPython HACL attribution and require both signed Quant render journeys · base bd66796a

No physical Samsung measurements. Host and emulator timings excluded from device acceptance.

## P06-27 · Match native Quant capture paths and verify PNG headers, dimensions and hashes · base dec202fa

No physical Samsung measurements. Host and emulator timings excluded from device acceptance.

## 2026-12-22 · P06-27 · 355b1bad · current decision

[bd66796a Python job](https://github.com/775878805Osamaha/TradeLab/actions/runs/51066777497/job/157676806281) · fixed synthetic Linux process IPC. 638 anchors, 4170 frames, 24 packs. Indexed p50 1.232 ms, p95 1.612 ms, p99 1.826 ms, maximum 2.305 ms. Cold 6000 seek 231.009 ms, worker peak 66220 KiB. Runner variability precludes a phone or speedup claim.
