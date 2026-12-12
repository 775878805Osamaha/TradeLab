# Pine native CLI: real Android guest execution (stage 12)

This stage executes the native C bridge and official Android CPython within a Google Android Emulator guest using Android's kernel/userspace, Bionic, and loader. It does not build/install an APK, modify Flutter or the chart, or connect to any market account. It does not establish native execution or performance on physical ARM64, Flutter/Dart in an Android process, production embedding, or complete TradingView parity. The arm64 deliverable remains cross-linked/ELF-audited, not executed.

## Pinned guest

- [SDK repository](https://dl.google.com/android/repository/repository2-1.xml): Google Android Emulator 37.3.10.0 build 16970787, Linux x86_64 archive SHA-256 `a4405349d8a9c52136ab7861e5331dc40e85574bd91cb8889a298a2ff4c52e26`; platform-tools 37.0.3 Linux SHA-256 `214548146cadb2ca3508143d8a1d4be4c59de5bb837253e3ede89ed74cf450d1`. The corresponding repository SHA-1 checks passed before extraction.
- [Google system-image archive](https://dl.google.com/android/repository/sys-img/android/x86_64-24_r08.zip): Android 7.0, API 24, default x86_64, revision 8, SHA-256 `c122b69f70a229186314ec9a6f7abedcc7a6ff7ed52cb6fdce0d4f1585c09f92`. Google's system-image repository SHA-1 matched before extraction.
- [Official Android CPython 3.14.11](https://www.python.org/downloads/release/python-31411/): x86_64 SHA-256 `01b813a6500a0408a5294883dec293ccd8aff1c8a906e4701aa097176c4b0cd0`. NDK r27d from stage 11 links both targets. The gate verifies the ABI, Android API note 24, 16 KiB alignment of core ELF LOAD segments, dependencies and seven bridge exports for x86_64 and AArch64.
- At execution the ADB guest reported `ro.build.version.sdk=24`, `ro.product.cpu.abi=x86_64`, `ro.kernel.qemu=1`, and image fingerprint `Android/sdk_phone_x86_64/generic_x86_64:7.0/NYC/4174735:userdebug/test-keys`. The probe needs Android shell, not launch of any guest application; consequently it need not wait for UI boot completion.

The host offered no `/dev/kvm`. The official emulator explicitly recommended its `ANDROID_I_WANT_MY_TCG=yes` software mode in the startup error. A separately initialized disposable AVD used that mode with `-accel off -no-window -no-audio -no-snapshot`. An existing sparse copy of the verified factory userdata image was supplied with the documented `-data` option, resolving the userdata creation sizing failure without modifying the original disk image or touching an existing device. An old-adbd symlink transfer failure required flattening checked relative package aliases locally to ordinary copies. No system partition was changed.

## Run on an authorized test Android guest/device

Use the verified CPython prefix matching the target and generate the bundle in a new output directory. Real/private market files are neither inputs to nor packed by this tool. Only discovered Pine dependency source files, offline runtime transport, the two native ELF products and synthetic vectors are allowed.

```sh
bash quant_lab/runtime_probe/android_stage11_build.sh \
  "$NDK_R27D" "$CPYTHON_ANDROID_PREFIX" "$OUT/elf" x86_64
PYTHONPATH=quant_lab python -m runtime_probe.android_stage12_bundle \
  "$OUT/bundle" "$OUT/elf"
bash quant_lab/runtime_probe/android_stage12_adb.sh \
  "$ADB" "$AUTHORIZED_SERIAL" "$CPYTHON_ANDROID_PREFIX" "$OUT/bundle" "$OUT/guest" 3
PYTHONPATH=quant_lab python -m unittest runtime_probe.test_android_stage12_bundle \
  runtime_probe.test_android_stage11 runtime_probe.test_native -v
```

The ADB script verifies the specified online serial, API level, ABI, allowlisted manifest and content hashes; uses a fresh temporary guest directory, transfers files without installing anything, and cleans it afterward. The native CLI checks ABI v1, one-shot job handles, pre-start cancellation, actual observed running-state cancellation (join before release; no partial output), error handling, and recovery. Five guest result frames cover historical, replay, realtime, compilation failure and a subsequent successful job. Comparison uses deterministic protocol fields (including output digests and event/drawing/cursor data), not wall timings.

The wall timings, if collected with the repeat option, include the ADB dispatch round trip, guest process initialization and the full small workload; they exclude transfer and emulator boot, and caches are not forcibly cold. They are not on-device CPU/RSS/latency or chart performance figures. Android 7's linker issued a non-fatal unsupported `DT_FLAGS_1` bit warning during native execution. Physical arm64, packaged Python dependency loading in an application namespace, full Android/Flutter isolate testing and device memory/power performance remain separate gates.

Verified on three fresh guest CLI processes against the same 36-file staged payload: all 15 response frames (five per trial) matched, and all six cancellation checks passed without returning partial results. The ADB+guest wall times were 22.896 s, 21.193 s and 24.266 s, median 22.896 s. The Android shell was usable while the UI boot flag was still unset. The 10 focused host tests passed; no APK was created.
