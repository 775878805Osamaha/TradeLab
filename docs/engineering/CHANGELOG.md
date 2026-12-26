# CHANGELOG

## 2026-12-26 · EP40 · numerical, broker and research checkpoint

Through 047e83c, closed gaps in MACD initialization, selected instrument and UTC retention, duplicate report work, spot profile volume, on-chain evidence, research receipts, market depth display and account foreground renewal.

## 2026-12-26 · EP40 · parallel source and validation

2bbcfd3 through f94027d added linked intervals, local alert checks, market snapshots, closed-prefix studies, study templates, five Pine indicators, guarded paper marks, bounded owner history and duplicate-pair refusal. The enrollment browser suite passed on ed6971a.

## 2026-12-26 · EP40 · source and evidence checkpoint

5d6ccc6 added searchable drawing names, groups and layer movement. Owner enrollment now has an opt-in bilingual browser bridge. 8daf4a6 introduces a private trust adapter, ticket claims, bounded reads and independent year reconciliation. The public Spot scanner and close alerts are being qualified separately.

## 2026-12-26 · Phase 06 · EP40 source candidate

Added opt-in EP40 Android source overlay, signed device challenge, encrypted compare-and-swap reference and retirement flag, mobile authorization, Demo balance, scoped quotes, history and closed-bar anchored analysis. Added research-boundary validation. EP39 targets and default deployment remain unchanged. [System evidence and estimates](evidence/EP40-SYSTEMS.md)

## 2026-12-25 · P06-25 · Provider and CI evidence

Recorded 2ec728e6 regression evidence, verified the old Preview user status via provider metadata and measured the incremental reader against 14bc646a. [Verified scope](evidence/EP39-FEASIBILITY.md)

## 2026-12-25 · P06-25 · Installation decision and split Preview

Added a private split Preview adapter, lease inventory without broker access, window pinning and stage integrity. Corrected the quote conclusion using actual build inputs. Added an incremental Chan reader and offline prefix audit. [Decision and evidence](evidence/EP39-FEASIBILITY.md)

## 2026-12-25 · P06-25 · Verified virtual return

Recorded successful Chromium navigation, authenticated synthetic handoff and denial of repeat redemption under the unchanged CSP. No additional deployment. [Evidence](evidence/EP39-RESUME.md)

## 2026-12-25 · P06-25 · Browser navigation under CSP

Changed the Chromium test from a CSP-incompatible string evaluation to a real navigation wait and exact external URL match. [Evidence](evidence/EP39-RESUME.md)

## 2026-12-25 · P06-25 · Resume expiry guard

Propagated the existing-access policy to market reads. Added a wall-clock Preview boundary check and a Chromium return journey with disposable loopback Redis and synthetic inputs. [Evidence](evidence/EP39-RESUME.md)

## 2026-12-25 · P06-25 · Private session recovery

Added exclusive first enrollment and a resume-only App Link path, including negative browser, approval race and acknowledgement loss tests. Kept dispatch disabled. [Evidence](evidence/EP39-RESUME.md)

## 2026-12-25 · P06-25 · CI checkpoint

Recorded CI completion at 0f080557, closed Preview inventory and remaining EP39 constraints. Documentation only. [Evidence](evidence/EP39-BOOTSTRAP.md#ci-at-0f080557)

## 2026-12-25 · P06-25 · Ambiguous registration response

Added private receipt reconciliation, two offline browser scenarios, a real-time loopback socket check and scoped CI triggers. [Evidence](evidence/EP39-BOOTSTRAP.md)

## 2026-12-25 · P06-25 · Private enrollment gate

P06-25 · Private first enrollment can now issue one pre-readiness nonce per custody epoch, separate from EP39 PKCE. Independent operator, owner-wide reservation, verified package/installation and an attested single DEMO VIEW lease are required. No public enrollment or broker route activated. Rechecked deadline and browser binding, delayed proof, single-account scope, lost replies, duplicate requests and revocation. [Evidence](evidence/EP39-BOOTSTRAP.md)

## 2026-12-25 · P06-25 · Identity stages

128fef52 · Hosted ACL evidence unchanged. CI 51797996435 verified SSO for all five previews, 220 gateway tests passed, zero skipped. Browser run 51797996490 passed five UI checks then failed before roundtrip because resolve() invoked redis-check-rdb. Preserve redis-server argv[0] and require the entire virtual ceremony on rerun.

P06-25 · Isolated Preview identity stages. Dedicated sensitive Preview variable TL_EP39_PREVIEW_B_IDENTITY_TOKEN. Upstash Free ACL GET and SET only on tl-preview:ep39-b:identity:*. Existing vault ACL unchanged. Bind each stage to installation, browser session and independent app challenge. SET NX PX creates a stage, IFEQ KEEPTTL replaces it with a used marker once.

## 2026-12-25 · P06-25 · Hosted conditional writes

P06-25 · Upstash Free ACL verified before and after. GET became GET + SET only, same tl-preview:ep39-b:demo-view-vault:* boundary, no channels. Preview B uses NX/IFEQ with PX, no Lua fallback. Production unchanged.

## 2026-12-25 · P06-25 · Hosted GET boundary

P06-25 · Protected Preview dpl_EXB4KeuDMqfbAYpRBPDTf5Jw4bcV from 7b36451a. Replacement ACL identity enabled with GET only on tl-preview:ep39-b:demo-view-vault:* and no channels. Previous identity OFF, credential still registered. Sensitive replacement scoped to Preview only. Production deployment unchanged. Hosted Upstash get_scope_verified: one random null inside and three explicit NOPERM outside. Memory lease check true. Readiness 503 disabled, quotes 426 disabled, provider not checked. Prior 7b36451a CI 9 workflows successful including 51789485039 (217 passed, zero skipped, loopback Redis). No hosted write, script or OAuth evidence. Keep old identity disabled. Before enabling hosted persistence, qualify conditional writes and TTL on synthetic isolated keys only. Require separate write authorization. No EVAL or financial access. Operator authority, account proof and enrollment still blocked.

## 2026-12-25 · P06-25 · Restricted runtime candidate

P06-25 candidate from 52bfc4ea. Explicit vault partition required. Preview B operator and GET diagnostic share restricted binding checks. Production candidate rejects mixed storage. Request-bound admission adapter requires operator-owned atomic inventory and browser binding. No issuer connected, default dispatch remains closed.

## 2026-12-24 · P06-25 · Read isolation

Managed Vercel REPL PING returned PONG, ACL command denied. Provider UI confirms Preview user off and GET only on the dedicated prefix. Owner confirmed empty password list. No repeat rotation. Production runtime and former-token rejection remain unproven. c319b9cf five workflows successful. Gateway 208 passed, 5 skipped. Desk integration 100 passed, 3 skipped. New read-scope tests 9/9 locally. Protected dpl_FtLcb4BqB8kFSy43DjD3WTtRPTqT reported leaseMemoryCheck true and storage not_configured before staging Preview-only origin and storage mode. No restricted token present. Provision scoped GET credential through private handoff only. Verify not_configured changes to get_scope_verified on a fresh protected Preview. Do not assume write or Lua isolation. Check provider revocation and request separate permission for Production runtime instrumentation.

## 2026-12-24 · P06-25 / P06-16 · Preview and portfolio

Five Production env-variable-rotated events at 19:30:05 UTC precede the live deployment by 25 seconds. No direct proof of rejection or runtime Redis use. Unchanged Preview-only vault variable. Protected Preview dpl_CPCaCd6H3vm8Q21JCceia48oQchW routes quotes to a separate closed Node server. Packaging adjusts relative imports for the gateway root. Preview health returned leaseMemoryCheck=true (synthetic AES-GCM reopen, revocation, simulated expiry, corrupt write refused), readiness 503 disabled and quotes GET 426 disabled. No real Redis restart, provider, WS 101, enrollment or device claim. Linux targeted Node 43 pass / 1 skipped, portfolio 14 pass / 2 skipped. Desk runtime requires CI dependencies. Equal-weight development diagnostics now attribute deepest drawdown to sleeves and track recovery separately in training and evaluation. Desk runtime opt-in --portfolio-risk-attribution requires --portfolio-benchmark-only. No approval or execution authority. Verify provider invalidation independently. Production has no active private Redis probe. Check scoped ACL after rotation, bind only dedicated Preview credentials, prove prefix isolation before writes. Require independent device and Demo evidence before enrollment. Do not promote this Preview.

## 2026-12-24 · P06-25 · Redis rotation

Managed Redis rotation recorded and applied at 19:30:05 UTC. One Production project on Free. Five integration variable timestamps advanced. Preview vault key timestamp unchanged. Redeployed the same Production source, all 17 source IDs matched. Vercel dialog also reported unchanged secrets. Reload and resource metadata confirmed rotation completion. Managed browser read zero keys. Public probe job 159664356682 matched baseline (owner 404, legacy disabled accounts, EP39 asset link match). No direct old-token rejection or new runtime Redis authentication proof. No OAuth. Verify revocation and runtime Redis access through private operator checks without publishing credentials. Preview user disabled per owner. Reissue only scoped access and test read isolation before writes. Keep enrollment and OAuth closed.

## 2026-12-24 · P06-25 · Preview B key

Preview B sensitive key created in project Preview scope (all branches). First backup attempt inactive. Use encrypted backup 02 only. No Production changes, Redis binding or OAuth. Protected diagnostic deployment dpl_Aq3RKyFLTnH1t5nZLzTkPfsgNhrr based on 24bf2c6f with temporary health instrumentation and adjusted imports returned 200 with matching key digest and AES-GCM round trip, readiness 503 disabled. Storage and provider unchecked. Linux bash helper 3/3 (fixture recovery, wrong digest and unrelated key rejected). Owner-provided Galaxy S20 Termux evidence shows script checksum OK and PREVIEW B RESTORE PASS for backup 02. Verified key recovery only. No hosted session, phone attestation or Demo ownership proven. Check existing free Upstash ACL support and restrict REST access to tl-preview:ep39-b:demo-view-vault:* before testing isolation, Lua and expiry. Do not use Production tokens. Keep OAuth and enrollment disabled. Production owner route 404 unresolved. Keep enrollment and connection off.

## 2026-12-24 · P06-25 · Shared free Redis

Added shared-restricted mode, same-store ACL checks and preview-b-recipient.sh.

## 2026-12-24 · P06-25 · Preview vault B

Private preview-vault-b.mjs uses the existing lease engine with an isolated Redis prefix and private backup interface.

## 2026-12-23 · P06-25 · Hosted routing audit

Production lacks owner-connect rewrite. New protected Preview routing health 200, anonymous 302, owner readiness intentionally 503. No live session, phone enrollment or provider access. [Deployment evidence and EP39 matrix](evidence/EP39-DEPLOYMENT-AUDIT.md)

## 2026-12-23 · P06-25 · Existing authorization review

Added private lease inspection and guarded passkey-to-OAuth redirect in the unmounted candidate.

## 2026-12-23 · P06-23 · Superseding archive correction

7a6ef3db changed a pinned runtime member. Restored research_model_adapters.py byte-for-byte to b80486f9 (blob a2d1d6e4). Only opt-in host WorkerBudget uses the one-second busy limit on all its connections. Existing CLI and EP39 keep 50 ms and can deny under contention. No baseline or signer changes.

## 2026-12-23 · P06-23 · Concurrent budget reservations

Model budget reservations tolerate brief SQLite writer contention. One conditional debit, no retry after an uncertain commit. Persistent locks deny provider calls.

## 2026-12-23 · P06-25 · Registration admission checkpoint

36f9197d consumed Redis authority on successful installation, guarded spot bootstrap release and removed a Dart analyzer warning. 076faf4e added the offline runtime journey. This checkpoint routes its enrollment steps through the unmounted protected Fetch adapter.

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

Release engineering only. No main merge or product substitution.

Use only [51163521552](https://github.com/775878805Osamaha/TradeLab/actions/runs/51163521552). Confirm exact EP39_RECIPIENT_PEM under the existing ctrader-signing environment. Await the required GitHub reviewer. Never rerun assembly. After approval check RECIPIENT_PIN_AND_SOURCE_MATCH, package 592001, EP38 signer, APK and manifest SHA-256 and encrypted artifact. No signed APK or device upgrade yet.

### Prior checkpoint


## 2026-12-22 · P06-27 · Empty recipient blocked the first job before assembly, corrected review pending

Release engineering only. No main merge or product substitution.

Use only [51163521552](https://github.com/775878805Osamaha/TradeLab/actions/runs/51163521552). Confirm exact EP39_RECIPIENT_PEM under the existing ctrader-signing environment. Await the required GitHub reviewer. Never rerun assembly. After approval check RECIPIENT_PIN_AND_SOURCE_MATCH, package 592001, EP38 signer, APK and manifest SHA-256 and encrypted artifact. No signed APK or device upgrade yet.

### Prior checkpoint


## 2026-12-22 · P06-27 · Offline receiver tested, protected review pending

Release engineering only. No main merge or product substitution.

Set EP39_RECIPIENT_PEM to the proven public certificate only in ctrader-signing before GitHub review of [51161459818](https://github.com/775878805Osamaha/TradeLab/actions/runs/51161459818). Check this run first. Do not repeat assembly. Require APK_SHA256, MANIFEST_SHA256 and CMS_SHA256 and retrieve ciphertext within one day. Samsung upgrade remains post-install.

### Prior checkpoint


## 2026-12-22 · P06-27 · One approved request waiting for protected review

Release engineering only. No main merge or product substitution.

Set EP39_RECIPIENT_PEM to the proven public certificate only in ctrader-signing before GitHub review of [51161459818](https://github.com/775878805Osamaha/TradeLab/actions/runs/51161459818). Check this run first. Do not repeat assembly. Require APK_SHA256, MANIFEST_SHA256 and CMS_SHA256 and retrieve ciphertext within one day. Samsung upgrade remains post-install.

### Prior checkpoint


## 2026-12-22 · P06-27 · [Private build decision](evidence/recipient-v2/DECISION.md)

Added source and recipient checks in offline transport at 9c2fc6f0 and closed the independent challenge. No product change.

### Earlier checkpoints (historical)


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
