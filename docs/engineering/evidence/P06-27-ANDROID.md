# P06-27 · 2026-12-22 · Android storage qualification

**No product migration or APK.** Read [baseline evidence](P06-27-STORAGE.md) and [distribution notes](EP39-DISTRIBUTION.md). Keep the [isolated source](https://github.com/775878805Osamaha/TradeLab/tree/audit/ep39-api33-storage-4554752a/tools/ep39_storage_probe) separate from product locks and signing.

## Recovered result

[fd2c54ce](https://github.com/775878805Osamaha/TradeLab/actions/runs/51010319922) booted, then failed with adb missing in the new shell. [03a2b6fb job](https://github.com/775878805Osamaha/TradeLab/actions/runs/51041799869/job/157591544806) restored platform-tools. The job log reports PASS ART API33 x86_64 Tink 1.9.0 → 1.24.0 → 1.9.0, 4.33.6 and negative cases. JVM dispatcher error/retry pairs 30 passed. AndroidKeyStore NOT RUN because the provider was absent in app_process. No Keystore seed, interrupt or recovery result. No app APK. Keep product migration blocked.

## Scope

- [Initial DEX job](https://github.com/775878805Osamaha/TradeLab/actions/runs/51008295883) compiled bytecode, then failed to start the emulator due to missing libpulse.so.0. [Runtime dependency correction](https://github.com/775878805Osamaha/TradeLab/actions/runs/51008702418) failed during emulator startup.
- Compare synthetic AES-SIV names, AES-GCM values, encrypted keysets, associated data, corruption and wrong wrapping key on API 33 x86_64. Load old and new code separately. Require the shaded runtime value 4.33.6. An absent AndroidKeyStore provider is an unexecuted case.
- Separate app-only sources target com.tradelab.storageprobe.ep39 without networking, shared UID or production credentials. Compilation only. Guarded copy of the default plugin cipher is distinct from Tink. It checks the synthetic RSA certificate, wrapped key preference and successful retry after a simulated unwrap error. Requires a separate authorized install to exercise the app path. No product plugin or real alias touched.
- Before selection exercise the full plugin caller, interrupted writes, missing preferences and aliases, transient faults, restart and database/session regressions. Never use a reset as recovery. Any alias loss needs a recoverable error without a new key. Keep ARM64 Samsung acceptance distinct from emulator evidence.

## Preflight

[OSV](ep39-android-osv.json) includes both 52-coordinate Maven profiles, 67 Pub entries and three Protobuf references, deduplicated to 125. No advisory returned on the isolated Tink 1.24.0 coordinate or reference 4.33.6. [GHSA](https://github.com/advisories/GHSA-735f-pc8j-v9w8) matches both older references. Shaded baseline patch unknown. No change to either SBOM. No clearance by absence of results.

Run python3 docs/engineering/evidence/check_ep39_conditions.py for SHA records, POM identity, source credits, Flutter terms, coroutine license, JCIP attribution and Kotlin third-party texts. Of 42 reviewed files, 40 conditional source records matched, one metadata-only, one Tink hold. This cannot verify complete linkage, installed license access or a replacement package.

Read-only signing environment observations agree with [earlier scope](e357e929-environment.json). One reviewer entry, self-review prevention disabled. Do not infer independent reviewer approval. Do not alter environment rules. Delivery now rejects unexpected fields, an alternate valid source hash, invalid size type, changed path and a second recipient. Only synthetic CMS content was used. Recipient identity, source commitment and final private delivery remain pending.

## Authorized isolated app result · 2026-12-22

b02a5c0b · Android 13 API 33 x86_64 application UID passed. Ephemeral independent signer, package com.tradelab.storageprobe.ep39 version 1. No EP38, ARM64 or Samsung access.

[Run 51049751107](https://github.com/775878805Osamaha/TradeLab/actions/runs/51049751107/job/157618569161) STAGED 3132, RECOVERED 3338, RESTARTED 3488. AES-GCM AndroidKeyStore wrapped the synthetic Tink fixture, RSA guarded default cipher recovered after injected unwrap failure. Rejected wrong AAD, tamper and missing alias. Original digest and decryption verified after forced stop between synced staging and commit. JVM 30 dispatch pairs separate.

The previous NOT RUN applies only to app_process. The old and candidate libraries used separate in-memory loaders in one test application. This does not prove Android package replacement or the Flutter plugin dispatch path. No fixture artifact upload.

## Android caller · 3af6ff5c

3af6ff5c · Android 13 x86_64 real Keystore in com.tradelab.storageprobe.ep39 passed. PIDs 2377, 2887 and 3251. No ARM64/Samsung claim.

12 Android fault/recovery pairs per process, 36 total. Wrapped preference missing, malformed or temporarily inaccessible on read, readAll, containsKey and write. Data and wrapped-key maps unchanged, original session readable after each failure. Real default RSA and CBC cipher, adapted MethodRunner, synthetic MethodCall/Result and preference fault injection. No Flutter channel or production installation. Candidate notice check and source package com.tradelab.integratedpreview.ctrader, 582001 → 592001 and certificate pin passed.

[Job](https://github.com/775878805Osamaha/TradeLab/actions/runs/51050640452/job/157621586310). The temporary failure is injected. No real device key invalidation or deletion. The probe exercises the default store separately from the Tink fixture. It does not test AndroidX encrypted preferences migration.

## a8218c3f · [API 33 caller and interruption proof](https://github.com/775878805Osamaha/TradeLab/actions/runs/51051623117/job/157624937164)

Disposable com.tradelab.storageprobe.ep39 code 1, temporary certificate, synthetic keys and records. Android 13 x86_64 emulator. STAGED 2402 interrupted after durable draft before commit, RECOVERED 3043 and RESTARTED 3284 after force-stop. Real AndroidKeyStore AES-GCM for the Tink 1.9.0 ↔ 1.24.0 fixture, separate default RSA-wrapped CBC preference path. Alias and certificate checks, old bytes, AAD, tamper and missing-key checks passed. Same 12 caller fault/recovery pairs per process (36 executions). Temporary denial injected. Adapted method runner with Flutter doubles, no platform channel or EP38 installation.

[8d482c5e](https://github.com/775878805Osamaha/TradeLab/actions/runs/51051736173) resolved the disposable ARM64 profile online and offline, 52 Maven inputs and 48 binary pins. Graph SHA256 bac56345ed48f8106db04568f0a87b6305390b4875c4a8432b062deeca336c23. [8c5f800e](https://github.com/775878805Osamaha/TradeLab/actions/runs/51053690177) compiled all nine guarded Java sources against Flutter profile embedding with warnings fatal. Neither proves an ARM64 device upgrade.

## cc1f681f · [first-use extension](https://github.com/775878805Osamaha/TradeLab/actions/runs/51054492211/job/157634697536)

Android 13 x86_64. STAGED pid 2956, RECOVERED 3320, RESTARTED 3486. Each phase requires AndroidCaller.newInstall to return before emitting PASS. The workflow prints the phase and 12 fault pairs per process. The first-use assertions are part of the phase, not a separate log counter.

A ContextWrapper scopes the fresh alias, preference filenames and marker directory within the disposable UID. It starts empty, reads null, writes a synthetic session, then reopens it using another caller. The marker, RSA certificate and successful read are checked across processes, wrapped-key map compared across caller reopen. The old-store exercise remains separate. This does not simulate a complete installed Flutter app upgrade or prove hardware-backed behavior on Samsung.

## Flutter channel · [cc6aedda test log](https://github.com/775878805Osamaha/TradeLab/actions/runs/51059478696/job/157651745680)

cc6aedda · synthetic com.tradelab.storageprobe.flutter code 1. Android 13 API 33 x86_64, ephemeral debug certificate, no INTERNET permission. UI taps reached STAGED 2397, RECOVERED 3582, RESTARTED 4106 across force-stops. Product appearance service, queue and plugin guard matched b15edf79 byte-for-byte.

The actual Flutter secure storage plugin uses its default RSA-wrapped AES-CBC preference format. A separate test channel uses Tink 1.24.0 AEAD with an AndroidKeyStore-wrapped keyset. The plugin stores that sealed fixture. Wrong AAD and changed ciphertext refused, original reopened. No replacement of the product storage format. No per-record crash claim from a stop after completed writes.

The probe invoked the real Flutter plugin through generated registration and a rendered button. It saved English and dark mode, reopened them and verified the RSA certificate fingerprint and sealed keyset. The additional synthetic channel checks authenticated encryption separately. This is neither a Samsung measurement nor a complete EP38 update or kill during the plugin write. The sibling workflow also ran the Java fixture automatically and is not counted as additional test coverage. No Android artifact was uploaded.

## Precommit experiment · ca42f218

[Flutter job 157670519480](https://github.com/775878805Osamaha/TradeLab/actions/runs/51064953429/job/157670519480) identified com.tradelab.storageprobe.flutter v1 and Android Debug, API 33 x86_64. Compared the isolated generator (6812 characters) and preference service byte for byte with dec202fa. A test-only pause was injected in the disposable copy after staging the light-mode edit but before commit. PID 2951 reached BEFORE_COMMIT via the Flutter button. After force-stop, 3564 reached RECOVERED with dark/English and the sealed fixture intact. A second force-stop and 3967 reached RESTARTED. The fixture checks include the RSA certificate, AAD and tamper rejection on a separate synthetic Tink channel. The default product format remains RSA-wrapped AES-CBC. No data migration to Tink.

[Java job 157670519433](https://github.com/775878805Osamaha/TradeLab/actions/runs/51064953514/job/157670519433) passed the 12 guarded caller cases in each of three processes. Do not add these to the 22 consumer count. Neither job proves an interruption during filesystem persistence or a real Samsung update. No test hook or APK belongs in the product.

## Mid-write stop · 337439f527122e8155ab9f5f3d56f1a1e041cfba

[Isolated Android job](https://github.com/775878805Osamaha/TradeLab/actions/runs/51073640942/job/157700356659) · Android 13 google/sdk_gphone64_x86_64, Android Debug, com.tradelab.storageprobe.flutter only. A rendered Flutter button saved a baseline with English and dark mode, sealed test data and the existing synthetic key identity. A second encrypted plugin write used 1 MiB of synthetic input. A test-only FileObserver inside the isolated plugin interrupted its own process on MODIFY after the XML had bytes and the Android backup existed. This was inside SharedPreferences persistence, not a pause before commit.

- PID 3211 reported 294556 bytes. After exit, independent run-as stat saw FlutterSecureStorage.xml at 294556 bytes and .xml.bak at 1021 bytes. Both are smaller than the pending value.
- PID 3852 reported RECOVERED. The incomplete key was absent and previous preferences, key identity and sealed data were usable. A fresh phase write persisted.
- PID 4479 reported RESTARTED. The prior fixture and key checks still succeeded. No test hook in product. The uninstrumented generator and preferences Dart service matched b80486f9cf147aefc411a05a4ff90e6ac213d627 byte for byte before adding the isolated observer.

This demonstrates one interrupted real XML save and restart on the specified emulator. It is not an fsync, power failure, Samsung or EP38 data test. No claim that Tink AEAD is the product preference cipher. Component-specific validation is in [the matrix](P06-27-CONSUMERS.md).
