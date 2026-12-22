# EP39 private distribution review
 
## 2026-12-22 current decision · CLOSED for the private owner preview only

[144 scoped decisions](product-592001/decisions.csv), [SBOM](product-592001/product.cdx.json), [source records](product-592001/README.md) and [credits](product-592001/THIRD-PARTY-NOTICES.zip) supersede provisional holds below for the specific binary set. 135 APPROVED, 4 RESTRICTED to this owner, 5 EXCLUDED lint tools, 0 BLOCKED. This is not permission for public distribution. The [inert rehearsal](https://github.com/775878805Osamaha/TradeLab/actions/runs/51075557860) verified 159 files. Independent negative tests rejected altered Expat text, changed decision bytes and an extension hash substitution. Rebuild was byte-identical. Carry terms, notices, modification descriptions and original Python license forward. A change to packaging, source, distro scope or binary selection reopens affected entries.

## Earlier evidence

This record covers generated profile inputs only. No distribution permission or APK is asserted.

## Included in source qualification

- The [full Gradle report](884ff862-profile.txt) resolves two direct Maven modules, Kotlin stdlib and the ARM64 Flutter profile engine, plus six plugin projects. Fifty further Maven modules are transitive. Online and offline results used the same warmed cache. An independent CI run produced the same report. The lock checks exact coordinates. It does not attest every AAR or JAR.
- [Cache metadata](884ff862-component-notices.json) includes 52 POMs, 38 module descriptors and four JARs. 49 POMs name Apache 2.0. [ListenableFuture 1.0](https://central.sonatype.com/artifact/com.google.guava/listenablefuture/1.0) identifies guava-parent 26.0-android and Apache 2.0. This small interface artifact is distinct from com.google.guava:guava. The two Flutter engine coordinates still require engine notices. Preserve upstream copyright and all applicable NOTICE files and identify modifications.
- Dart lock contains 9 direct and 62 transitive packages including 4 SDK packages. All 67 hosted packages have notice hashes matching prior evidence. The vector_math 2.4.3 LICENSE has the same digest as the prior 2.4.4 LICENSE. Package versions remain distinct. Verify Flutter's actual bundled notices and native plugin notices before distribution.
- The [component register](ep39-component-register.csv) includes exclusions. The [CycloneDX inventory](ep39-profile.cdx.json) lists 317 included components in the observed research profile. It is not a merged APK inventory or a complete toolchain SBOM.

## Native and research boundary

- [CPython v3.14.11 Android recipe](https://github.com/python/cpython/blob/v3.14.11/Android/android.py) identifies OpenSSL 3.5.10, SQLite 3.53.4, bzip2 1.0.8, libffi 3.4.4, xz 5.4.6 and zstd 1.6.0. These are recipe versions. Only libcrypto yielded an independent OpenSSL version string. No SQLite version string was detected. Check sqlite3.sqlite_version and compile options on the target.
- Eight ARM64 libraries were hash-checked. libcrypto and libssl match upstream archive bytes. The normalized SQLite runpath changes the ELF digest. Preserve both digests and the transformation record. Include OpenSSL Apache 2.0 terms and applicable attribution. [SQLite core](https://sqlite.org/copyright.html) has a public-domain dedication. Evaluate linked extensions separately. Four TradeLab native libraries need an ownership and linkage check. The Python library is tied to the official Android archive.
- CPython LICENSE.txt in the runtime matches the upstream LICENSE byte digest. Retain it and record runtime changes. Two of the previous 54 extensions are excluded, _ctypes_test and _remote_debugging. Remaining 52 retain prior hashes. Check the 20 flagged extension rows, including Expat 2.11.0 and libmpdec 2.5.1 per bundled headers. Resolve actual static dependencies and version-specific text including zstd. [Source digests](884ff862-origins.json) establish review inputs only.
- Private local research only for the 134 research module entries including data. Preserve timezone and other data notices. Research and Replay receipts bind 960 and 926 members respectively. Archive integrity here is independent of signed worker report verification.
- Keep Freqtrade, orjson, VectorBT and NautilusTrader out of the Android payload. No license exception inferred from private testing. Preserve existing isolated comparison results. Do not import research-only packages via a plugin or nested ZIP. Test workspaces retain test dependencies and their advisory record.

## Before signing

Reconcile resolved binaries and SDK notices against an approved bundle, bind the actual private workflow to the reviewed host, strict locks, archive digests, signing certificate and exact source, and review downloaded tools. All 118 direct external action uses in the 16-workflow sample are commit-pinned. Six JavaScript actions reference bundled Node entrypoints. The pinned Flutter composite references actions/cache@v5 twice conditionally. The EP39 profile sets cache false and leaves pub-cache unset. Other workflows enable cache. Do not rely on cache conditions to attest nested code or on static workflow checks to attest the SDK.

Recheck trusted extracted artifacts with `python docs/engineering/evidence/ep39_review.py PROFILE_DIR NATIVE_DIR`. Verify the artifact archive SHA256 and producer first. This script performs offline comparisons. Refresh OSV and development advisories separately before promotion.

## External binaries · 5d10ac38

[Artifact receipt](5d10ac38-binaries.json) covers 30 AAR and 18 JAR inputs plus three platform selectors and one BOM. It supersedes metadata-only coverage for these Maven files. Same-file references for core 1.17.0 and lifecycle-viewmodel 2.7.0 occur twice each. Conflicting file paths are rejected. The 48 distinct hashes now appear in the SBOM. Network and warmed-cache offline resolution matched. The final gate also compares to the recorded receipt.

The scan counted 6613 class entries, not unique classes. It checked archive CRCs, one level of nested JARs, common test package prefixes and ELF class, byte order and machine of two shared object entries in the Flutter ARM64 input. No test class prefix matched. This does not inspect merged DEX, plugin project outputs, Android resources or every nested format.

Six files contained a matching notice filename. For the remaining 42 files, collect external terms, applicable copyrights and NOTICE text separately. A missing filename is not proof that redistribution is forbidden or allowed. Do not approve a private package from this receipt alone. Binary contents in the Flutter and native research profiles are separate inputs and may overlap in the final package.

## Current review · supersedes the earlier metadata-only statements

See [per-file status](ep39-42.csv) and [notice candidate](THIRD-PARTY-NOTICES.zip). Every one of the 42 files has a matching source artifact or an engine distribution record. No license was assigned merely from absence of a file. Forty-seven Maven source archives across the 48 binaries were independently fetched and verified by hash. The remaining profile JAR contains two ARM64 shared objects. Their bytes match the corresponding flutter.jar files from the [engine release](https://storage.googleapis.com/flutter_infra_release/flutter/95122026668d749d712dbdb069255e7385e5029f/android-arm64-profile/artifacts.zip). That release directs attribution to [sky_engine.zip](https://storage.googleapis.com/flutter_infra_release/flutter/95122026668d749d712dbdb069255e7385e5029f/sky_engine.zip). Its LICENSE digest is 0d5050142d6b4605704d8844fcd5656ac23e718cf8f7d1e41149950da5edb4ef.

40 components remain conditional on applicable notice retention and linkage review. Tink remains on explicit hold. One is manifest-only. No Android package may be distributed while approval of its actual inputs is outstanding. Removing mandatory libraries independently would break the approved runtime. Quarantine the whole candidate until the holds are resolved.

- JSR305 3.0.2 · the four source files GuardedBy, Immutable, NotThreadSafe and ThreadSafe have corresponding class entries and identical Brian Goetz/JCIP [CC BY 2.5](https://creativecommons.org/licenses/by/2.5/legalcode.en) credits. Preserve the author, titles, original links, license URI, Apache terms and any applicable changes. Verify the notices are accessible in the actual distribution.
- Tink Android 1.9.0 · 360 relocated protobuf classes were observed. See the [normalized APIs and storage check](P06-27-STORAGE.md). [Build dependencies](https://github.com/tink-crypto/tink-java/blob/v1.9.0/tink_java_deps.bzl) mention Java Lite 3.19.6 and a protobuf 21.9 source tree. Normalized class names matched Java Lite 3.21.9, versus two additional entries compared to 3.19.6. This is insufficient to identify the exact embedded revision. Both candidate upstream license texts have SHA256 6e5e117324afd944dcf67f36cf329843bc1a92229a8cd9bb573d7a83130fea7d. Included once. Verify the actual version and refresh its advisory disposition before promotion.
- [Kotlin 2.4.20 upstream mapping](https://github.com/JetBrains/kotlin/blob/v2.4.20/license/README.md) · five shared or JVM sources identify GWT, Guava, ThreeTenBP and Boost portions. The notice bundle includes each matching text plus the upstream copyright, compiler context and source map. Guava-derived arithmetic in the standard library is distinct from the excluded test dependency.
- Both digest-matched coroutines JARs declare version 1.8.1 internally. Their release LICENSE.txt contains the JetBrains and contributors credit. Lifecycle-common-java8 2.7.0 has identical 261-byte source and binary artifacts, with only META-INF/ and a Manifest-Version entry. Keep the metadata record. No inference about other lifecycle modules.
- Flutter embedding and ARM64 · all 454 Java classes and both native files match the exact engine bundle byte for byte. The bundle license pointer and the complete sky_engine license match the archived notices. [Receipt](ep39-distribution-inputs.json) and [recheck](ep39_distribution_inputs.py) cover these pre-build inputs. Keep post-build verification of actual bundled notices and plugin outputs mandatory.

The new delivery gate retains the distinction between neutral test inputs and the additional public history binding. See [private gate](EP39-PRIVATE-GATE.md).

## Shaded dependency disposition

[Two provisional versions](protobuf-screen.json) match [GHSA-735f-pc8j-v9w8](https://github.com/advisories/GHSA-735f-pc8j-v9w8). Neither is proven to be the exact shaded build. Do not infer exploitability or clearance. Maintain the hold on Tink 1.9.0 and any package containing it.

[Alternative comparison](comparison39.json) records Maven file digests and separate lookup rows. Compare upstream [1.16.0](https://github.com/tink-crypto/tink-java/blob/v1.16.0/tink_java_deps.bzl) and [1.24.0](https://github.com/tink-crypto/tink-java/blob/v1.24.0/MODULE.bazel). A declared dependency is not proof of the shaded file version. The isolated 1.24.0 experiment also pins Gson 2.13.2 and Error Prone annotations 2.41.0 from Maven Central. It cannot update the reviewed lock or trigger assembly. Verify removed API usage, stored-key migration, notices and shaded components independently before any product change. Do not regenerate or reset user keys.

[AndroidX storage references](ep39-storage-refs.json) list 19 direct public member descriptors from security-crypto 1.1.0-alpha06. The arrays keyed by Tink version list missing descriptors, both empty. Reproduce with ep39_storage_refs.py and the digest-checked AAR followed by the two JARs. The SHA-matched flutter_secure_storage 9.2.4 archive uses EncryptedSharedPreferences and requests 1.9.0 in its Android build.gradle. Check initialization failures explicitly, since falling back to a different store may look like data loss.

## Candidate-only documents · 2026-12-22

[Candidate SBOM](candidate-1.24/profile.cdx.json) and [notice bundle](candidate-1.24/THIRD-PARTY-NOTICES.zip) keep active pins untouched. [Consistency check](check_ep39_candidate.py). All 52 Maven module names agree. The changed binaries, sources and POMs were downloaded from the [recorded Maven URLs](ep39-isolated-terms.json) and all nine SHA256 values matched. No LICENSE, NOTICE or COPYING filename in those six JARs. Preserve Apache-2.0 text, source credits and the nested Protobuf 4.33.6 BSD-3-Clause text. The unchanged security-crypto POM still describes a requested dependency, not the selected resolution.

- SBOM SHA256 3b87fa9dff32bfc7a19929feda4467d1063fc84e65200bb3c2ee1a1bf9a81ba5
- Notices SHA256 75d650b99542b71b78624301e1bf233186f377d5c3e98e2037d2227426d7dbb4

Projected inventory only. Verify the guarded plugin source, resolved graph, embedded linkage, complete native notices and sign-off before promotion. Inspect packaged assets and installed readability after separate approval.

## Product source selection · c3c0dc5d and 8fdfbe83

The product source verifier now requires the [active Maven SBOM](ep39-product-maven.cdx.json), [Gradle lock](../../../flutter_app/tool/engineering_preview/ep39/gradle.lockfile), byte-matched regenerated plugin and [notice bundle](candidate-1.24/THIRD-PARTY-NOTICES.zip). The older top-level notice archive remains a historical generator input. The signed-package checker requires the same new notice hash. Historical experiment labels do not authorize delivery.

[51057523811](https://github.com/775878805Osamaha/TradeLab/actions/runs/51057523811) reproduced online/offline graph bac56345ed48f8106db04568f0a87b6305390b4875c4a8432b062deeca336c23, 52 Maven modules, six plugin projects, 48 artifact hashes. Tink 1.24.0, Gson 2.13.2, Error Prone annotations 2.41.0. Embedded Protobuf 4.33.6 is identified in the earlier shaded review. App Links and non-exported services verified at source only. No APK.

[51058070034](https://github.com/775878805Osamaha/TradeLab/actions/runs/51058070034) arm64-native job 157646954618 passed 20 tests plus native Replay and Research comparisons against pinned inputs including CPython license, research SQLite extension and JNI. Public observation skipped. No new physical-device evidence. Verify modified plugin attribution, nested library conditions, final review and private recipient before authorization.

## 2026-12-22 · Product input decision at dec202fa5718e830f0dc56994003f5c305ae1889

This supersedes the earlier candidate paths and the Tink metadata-only hold. Use [product evidence](product-592001/README.md), [SBOM](product-592001/product.cdx.json), [register](product-592001/product-licenses.csv) and [product archive](product-592001/THIRD-PARTY-NOTICES.zip). Do not ship the legacy candidate. SHA-256 6ee68038e59150bec3f9cf3ce23e078aa0c5aa1c488e0acb03c766931e230fb7. [Rehearsal](https://github.com/775878805Osamaha/TradeLab/actions/runs/51067285381/job/157678532547) compared all 157 members and the staged pin. This covers Flutter engine notices, modified guarded storage attribution, Tink 1.24.0 with shaded Protobuf Lite 4.33.6 and the newly identified HACL MIT text. Four local bridges use Python, JNI or platform headers and their direct dynamic imports were reconciled. CPython runtime LICENSE.txt is retained separately. The sqlite3 dependency and extension occur in Research, not the reduced Replay runtime.

Remaining source review concerns the statically included portions of CPython Android extensions and any nested redistributable code not covered by the archive. Compare the exact recipe and component terms with selected binary inputs, resolve remaining conditional entries of 42-component-review.csv and record an inclusion or exclusion decision. Direct ELF dependencies alone cannot close that question. Keep the delivery path disabled. Inspect packaged notices, ABI and actual merged manifest only after a separately approved build.
