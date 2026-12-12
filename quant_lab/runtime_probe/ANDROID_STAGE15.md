# Android ARM64: full offline CLI package gate

The [official Android 16 KiB guidance](https://developer.android.com/guide/practices/page-sizes) separates ELF LOAD alignment, ZIP APK alignment and execution on a 16 KiB target. The [official CPython Android instructions](https://docs.python.org/3.14/using/android.html) likewise distinguish embedding and packaging the standard library. This gate covers the first part and validates the exact offline CLI standard-library payload. It does not build an APK, edit the Android or Flutter project, assert that an APK is aligned, or imply the runtime has executed on Android ARM64.

## Measured on the ARM64 artifact

- Inputs: the pinned **Android NDK r27d / API 24** ARM64 bridge and CLI retained from Stage 12, official **CPython Android 3.14.11 ARM64** prefix, and a freshly staged Stage 15 probe built from the pinned revision's source tree. The retained bridge was not relinked for this audit; its matching source is unchanged from its prior native build.
- The full upstream library package is **not accepted**. Its SQLite library declares an absolute ELF dynamic RUNPATH of `/usr/local/lib`. The isolated Pine runtime does not import SQLite. The optional `--pine-only` payload excludes the three exact SQLite loader paths plus the ABI's `_sqlite3` extension, without editing any upstream binary. This is not a general CPython/Quant Lab package, and the default full-prefix gate remains strict.
- The Pine-only CLI stages **2,568 files**, including **79 ARM64 ELF files**, with a payload size of **74,823,581 bytes**. All checked ELF LOAD alignments are at least 16 KiB and congruent with file offsets. Each ELF note reports an Android minimum API no later than 24, dependencies resolve by exact filename in the designated loader roots or on the explicit Android system-library allowlist, there are no absolute linker search paths, the smoke executable uses Bionic's `/system/bin/linker64`, and SHA-256 is checked again after staging. Receipt SHA-256: `15b01f5864ad0b8b77cee4d86a9b3bfb8cad11c0bb3badd711f314412ca421ad`.
- Nine unit tests passed. An ADB device inventory contained **no authorized connected target**. The local host is x86_64 and its only verified emulator image is Android 7 x86_64. Attempts to fetch the official NDK archive on this run timed out; no fresh NDK build is claimed. Neither this gate nor prior x86_64 guest execution proves current ARM64 Bionic execution, CPython initialization, Dart FFI on Android, foreground/background transitions or physical-device performance.

## Reproduce without an APK

Use trusted NDK and CPython input directories for the required ABI; keep the stage outside the repository and do not place private market data in it. Its only generated vectors are synthetic.

```sh
bash quant_lab/runtime_probe/android_stage11_build.sh \
  "$NDK_R27D" "$CPYTHON_ARM64_PREFIX" "$OUT/elf" arm64-v8a
PYTHONPATH=quant_lab python -m runtime_probe.android_stage12_bundle "$OUT/probe" "$OUT/elf"
PYTHONPATH=quant_lab python -m runtime_probe.android_stage15_package \
  "$CPYTHON_ARM64_PREFIX" "$OUT/probe" --pine-only --stage "$OUT/cli"
```

On an **explicitly authorized ARM64 test target**, first check `adb -s "$AUTHORIZED_SERIAL" shell getconf PAGE_SIZE`; keep 4 KiB and 16 KiB results separate. Then run the existing no-install ADB CLI verification against the exact staged files:

```sh
bash quant_lab/runtime_probe/android_stage12_adb.sh \
  "$ADB" "$AUTHORIZED_SERIAL" "$OUT/cli/python" "$OUT/cli/probe" "$OUT/guest" 3
```

The CLI verifies deterministic protocol fields, cancellation, typed errors and recovery. Its dedicated shell process is distinct from Flutter: Dart isolates share a process, so a Bionic fault in an in-process bridge can terminate the entire app regardless of isolate. An Android product option must use a dedicated non-UI service process with bounded IPC and death/rebind semantics; the CLI does not establish that service, and an Android package/device test remains subject to approval. On-device acceptance must test both death and controlled cancellation, foreground/background transitions, permitted offline access, repeated worker initialization, and native buffer release while the UI process remains healthy.
