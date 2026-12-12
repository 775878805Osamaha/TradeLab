# Stage 18: explicit-target Android CLI preflight and parity receipts

`android_stage18_device` provides two paths. `preflight` verifies the independently
pinned package locally and reads the explicitly selected, authorized ADB device.
Android ABI **and** native kernel architecture must both match (e.g., arm64-v8a
and aarch64), API must be at least 24, and the observed page size must match the
selected 4 KiB or 16 KiB test. It does not upload or initialize the probe.
`run` repeats preflight, begins a bounded deployment to fresh device scratch
space, and runs the existing attested CLI without a build, sideload or APK.
It refuses to overwrite existing evidence and terminates a stalled local
subprocess group. A timed-out deployment does not emit a success receipt.

The run verifies the read-back manifest against the pinned package and
recompares every original result frame against the independently generated
Linux vector output. `preflight.json` and `parity-receipt.json` bind the ABI,
page size, pinned package, native vector result, host-observed wall timing
and integrity evidence. The count of cancellation checks is transferred
from valid successful CLI exits; neither cancellation creates a result row.
Keep the original NDJSON and log files beside the receipts.

## Authorized ARM64 target runbook

Use the pinned NDK and CPython package audit in [Stage 16](ANDROID_STAGE16.md)
with the optional regression-test-omitted profile. Keep 4 KiB and 16 KiB
results separate. Use the SHA-256 independently saved when reviewing the
staged package, and explicitly set the serial of the authorized test target.

```sh
PYTHONPATH=quant_lab python -m runtime_probe.android_stage18_device preflight \
  --adb "$ADB" --serial "$AUTHORIZED_SERIAL" --abi arm64-v8a --page-size 16384 \
  --staged "$OUT/cli" --receipt-sha256 "$REVIEWED_RECEIPT_SHA256"

PYTHONPATH=quant_lab python -m runtime_probe.android_stage18_device run \
  --adb "$ADB" --serial "$AUTHORIZED_SERIAL" --abi arm64-v8a --page-size 16384 \
  --staged "$OUT/cli" --receipt-sha256 "$REVIEWED_RECEIPT_SHA256" \
  --results "$OUT/guest-arm64-16k" --repeats 3 --timeout 240
```

The cloud only exposes an x86_64 host and the cached official x86_64 emulator.
No authorized ARM64 target, KVM device, or USB passthrough was observed. The
ARM64 slim package refreshed against `bc1c4fe` has **904 files**, **79
16 KiB-aligned ELFs**, **40,630,530 bytes**; receipt
`0418b75fee0abf9c6d22688b188edfef565eafbc39df067d1741d3223796e1c1`.
The existing bridge/CLI ELF binaries were reused from the pinned NDK build;
the staged engine source is from `bc1c4fe`. Static ARM64 audit is not Android
ARM64 execution, an APK alignment test, an FFI/Flutter measurement, or
background/foreground and application process isolation acceptance.

## Actual x86_64 Android validation

On the official Android 7 / API 24 software emulator, the wrapper verified
**904/904** guest payload files and two native CLI trials, with **10/10**
matching historical/Replay/realtime/error/recovery frames. Both pre-start
and both in-flight cancellation checks passed. The original linker warning
is retained in redacted diagnostics; both trials exited successfully.
Observed ABI and kernel were x86_64, with **4 KiB** pages. The two wall timings
were **21.366 s** and **30.966 s** for ADB dispatch plus the full synthetic
guest workload, not startup-only, mobile UI, ARM64, or production latency.
Package SHA-256:
`0b3d97dddd89b991d91e59d4725461bf79b064bb1b581a5939b3848727707738`.
The matching deterministic projection across both trials has SHA-256
`e78cf8d114027517ff1c7f8779d67824b22ecd3c77d8f1461e0c37c4d22aa97c`.
