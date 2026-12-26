# Android Stage 17: attested native execution on x86_64, no APK

The attested Stage 16 runner could upload a full CLI payload to Android 7
but its individual ADB pull transactions did not finish before the test
emulator was killed. On targets with tar, the runner now hashes a single
stream backed by the guest filesystem and does not extract it or create a
second per-file host copy. Each archive file must appear exactly once, be
regular and non-sparse, belong to the attested path set, and match its SHA-256.
Unexpected paths, corrupt bytes, links, duplicates and missing files reject
the package before execution. A target without tar still uses the original
verified ADB pull path. This checks transfer integrity, not a compromised guest.

## Independently measured Android CLI run

- Exact engine source: `70baebdf` (Stage 17 baseline); Android 7.0 / API 24
  official x86_64 Google Emulator image; Bionic; **4096-byte pages**. Host
  emulation was software on x86_64, not an Android ARM64 test.
- The Stage 16 slim CPython-only profile with newly staged engine modules
  contained **903 files and 41,123,068 bytes**; **903/903** files verified
  byte-for-byte by SHA-256 through the guest. Package receipt SHA-256:
  `e61ef5c794f47bfe1885a56aa08950366fe08c43707a98a5686266e06774e52d`.
- Native C bridge initialized official embedded CPython. **Five deterministic
  smoke frames** matched the Linux vector outputs: historical, Replay,
  realtime, expected compile error, and a successful job after error. The
  CLI also passed pre-start and in-flight cancellation (nonzero process
  exit on failure; neither adds a result frame).
- **22.624 s** host-observed ADB + guest wall for one process and the complete
  small workload, excluding transfer and emulator startup. Not a controlled
  before/after benchmark or a device, UI, startup-only or realtime latency
  figure. Android 7 reported a nonfatal linker flags warning.
- Raw five-response NDJSON SHA-256:
  `371be6fb0627597751e9a802481a4ec91d4b8b8abf1fede078b8b4227a98ef2a`.
  Linux expected deterministic frames SHA-256:
  `e49abbeb81b87642cdd610ea0bfa1772388c7324c6a19a5aac6c0bd28581b1db`.

Commands and approval/target requirements remain as in [Stage 16](ANDROID_STAGE16.md).
Only synthetic CLI vectors were staged, not market feeds or private scripts.
This does **not** establish full-script or ARM64 execution, guest Dart FFI,
4 or 16 KiB device behavior for ARM64, application process recovery, or any
APK/Flutter app lifecycle. There was no authorized ARM64 device or image
available to this host, and no APK was built or installed.
