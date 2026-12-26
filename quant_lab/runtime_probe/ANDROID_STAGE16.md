# Android Stage 16: audited CLI deployment and smaller CPython package

The no-APK deployment option binds the local staged payload to an independently
recorded SHA-256 receipt, requires the authorized device ABI and an explicitly
expected page size (4 KiB or 16 KiB), and reads the ADB-transferred payload back
from the guest before starting the CLI. Every restored filename and digest is
checked, including the Python library, executable, sources, and vectors. It
rejects unknown files and dependency drift. Android 7 lacks the usual shell
`getconf` and `sha256sum` commands; the runner can read the executable mapping's
kernel page size from `/proc/self/smaps` and always verifies hashes after the ADB
round trip, rather than disabling either check. The legacy non-attested runner
remains available for prior standalone fixtures, but must not be used for this
release gate.

The opt-in slimmer package excludes only CPython's top-level
`python3.14/test/` regression corpus. Runtime modules, `unittest`, all native
extensions and aliases, encodings, and instrumentation remain unchanged.
On the pinned ARM64 package and the same source/ELF inputs, this changed
**74,830,037 bytes (2,569 files)** to **40,608,072 bytes (902 files)**:
**34,221,965 bytes removed (45.73%)**. There are **79 unchanged ARM64 Android
ELFs**, all still passing the API 24/16 KiB/loader dependency checks. This
is a CLI directory size, not an APK/APK download size or RSS measurement.

| ARM64 static receipt on the Stage 15 engine source | SHA-256 |
| --- | --- |
| Full Pine-only baseline | `1e3f94d0a0b08f498047c00e8042b7eeb73d81d860733bc4bc326ff205ba32b7` |
| Excluding only CPython's regression corpus | `397f4571cc26e2018987e65c444d082ce4c6e58883021f061fcabc450652164b` |

Stage 16 host acceptance added immutable pin, different ABI, same-size
library corruption, resealed receipt, guest name collision, injected files,
escaping names, and duplicate/changed/missing round-trip files. This is not a
production signing scheme or a guarantee against a compromised guest. Staging
and unpacking must be done using the official pinned inputs.

## Reproduce

```sh
# OUT must be a fresh scratch path (not the repository). The pinned NDK/CPython
# are the same as Stage 15; use the specific authorized serial, not auto-pick.
bash quant_lab/runtime_probe/android_stage11_build.sh \
    "$NDK_R27D" "$CPYTHON_ARM64_PREFIX" "$OUT/elf" arm64-v8a
PYTHONPATH=quant_lab python -m runtime_probe.android_stage12_bundle "$OUT/probe" "$OUT/elf"
PYTHONPATH=quant_lab python -m runtime_probe.android_stage15_package \
    "$CPYTHON_ARM64_PREFIX" "$OUT/probe" --pine-only --omit-cpython-test-suite --stage "$OUT/cli"

# Use the hash independently saved when reviewing the original stage receipt,
# not a hash calculated ad hoc from a potentially changed payload.
TL_STAGED_ROOT="$OUT/cli" \
TL_PACKAGE_RECEIPT_SHA256="$REVIEWED_RECEIPT_SHA256" \
TL_EXPECTED_ANDROID_PAGE_SIZE="$EXPECT_4096_OR_16384" \
bash quant_lab/runtime_probe/android_stage12_adb.sh \
    "$ADB" "$AUTHORIZED_SERIAL" "$OUT/cli/python" "$OUT/cli/probe" "$OUT/guest" 3
```

The local environment is x86_64 with only the official x86_64 test image
cached and no attached authorized ARM64 device. Do not infer execution,
Android process isolation/delivery, startup or chart timings, battery use,
application thread health, or APK integrity for ARM64 from the static gate or
an x86_64 smoke. Device gates require 4 KiB and 16 KiB runs kept separate,
native execution against the identical fixtures, and a separately authorized
Flutter build for in-app FFI/background/foreground measurements.
