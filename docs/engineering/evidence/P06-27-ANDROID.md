# P06-27 · 2026-12-22 · Android storage qualification

**No product migration or APK.** Read [baseline evidence](P06-27-STORAGE.md) and [distribution notes](EP39-DISTRIBUTION.md). Keep the [isolated source](https://github.com/775878805Osamaha/TradeLab/tree/audit/ep39-api33-storage-4554752a/tools/ep39_storage_probe) separate from product locks and signing.

## Scope

- [Initial DEX job](https://github.com/775878805Osamaha/TradeLab/actions/runs/51008295883) compiled bytecode, then failed to start the emulator due to missing libpulse.so.0. [Runtime dependency correction](https://github.com/775878805Osamaha/TradeLab/actions/runs/51008702418) awaiting final review.
- Compare synthetic AES-SIV names, AES-GCM values, encrypted keysets, associated data, corruption and wrong wrapping key on API 33 x86_64. Load old and new code separately. Require the shaded runtime value 4.33.6. An absent AndroidKeyStore provider is an unexecuted case.
- Separate app-only sources target com.tradelab.storageprobe.ep39 without networking, shared UID or production credentials. Compilation only. Guarded copy of the default plugin cipher is distinct from Tink. It checks the synthetic RSA certificate, wrapped key preference and successful retry after a simulated unwrap error. Requires a separate authorized install to exercise the app path. No product plugin or real alias touched.
- Before selection exercise the full plugin caller, interrupted writes, missing preferences and aliases, transient faults, restart and database/session regressions. Never use a reset as recovery. Any alias loss needs a recoverable error without a new key. Keep ARM64 Samsung acceptance distinct from emulator evidence.

## Preflight

[OSV](ep39-android-osv.json) includes both 52-coordinate Maven profiles, 67 Pub entries and three Protobuf references, deduplicated to 125. No advisory returned on the isolated Tink 1.24.0 coordinate or reference 4.33.6. [GHSA](https://github.com/advisories/GHSA-735f-pc8j-v9w8) matches both older references. Shaded baseline patch unknown. No change to either SBOM. No clearance by absence of results.

Run python3 docs/engineering/evidence/check_ep39_conditions.py for SHA records, POM identity, source credits, Flutter terms, coroutine license, JCIP attribution and Kotlin third-party texts. Of 42 reviewed files, 40 conditional source records matched, one metadata-only, one Tink hold. This cannot verify complete linkage, installed license access or a replacement package.

Read-only signing environment observations agree with [earlier scope](e357e929-environment.json). One reviewer entry, self-review prevention disabled. Do not infer independent reviewer approval. Do not alter environment rules. Delivery now rejects unexpected fields, an alternate valid source hash, invalid size type, changed path and a second recipient. Only synthetic CMS content was used. Recipient identity, source commitment and final private delivery remain pending.
