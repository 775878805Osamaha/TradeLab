# Stage 13: persistent Dart isolates over the local C ABI

The SDK-only Linux probe runs two persistent Dart worker isolates rather than spawning one isolate per request. Each worker admits a single job, owns a reply channel per job, and shuts down explicitly. Only the owner frees the native job, after the worker has finished and the result has been copied. The probe cancels an observed running job in one isolate while the other receives an unrelated historical request. It verifies no partial cancellation output, reuses the cancelled isolate for replay, executes realtime independently, then checks a compile error and recovery on the same worker. This is an execution probe, not evidence of parallel CPython bytecode.

## Reproduce

With the verified Dart 3.14.3 Linux SDK from [stage 11](ANDROID_STAGE11.md), a Linux C compiler and matching embeddable shared CPython:

```sh
PYTHONPATH=quant_lab TRADELAB_DART="$DART_SDK/bin/dart" python -m unittest \
  runtime_probe.test_android_stage13_dart runtime_probe.test_android_stage12_bundle \
  runtime_probe.test_android_stage11 runtime_probe.test_native -v
"$DART_SDK/bin/dart" analyze quant_lab/runtime_probe/android_stage13_dart_pool.dart
```

The test compiles the native bridge from the checkout, generates only synthetic input frames, and compares all five final responses against the Python baseline. Without the opt-in SDK variable the Dart executable test is skipped, not counted as exercised.

Observed on Linux x86_64 with Dart 3.14.3: clean static analysis; 11 focused tests passed (including fresh bridge compilation and actual Dart execution). Five additional fresh Dart processes each matched all five frames and completed isolated in-flight cancellation. Process phase stopwatches, in milliseconds (median [min, max]): embedded Python initialization 11.414 [10.908, 29.182], startup of two Dart workers 10.051 [9.002, 14.978], small job batch 85.496 [81.110, 122.885]. These stopwatches exclude Dart process/JIT startup and include native Python import on first job; CPU load and caches were not controlled. They are not production latency or a device benchmark.

## Android runtime remains a separate gate

Stage 12 proved the Bionic CLI on an x86_64 Android guest, not Dart in an Android application. This host exposes no KVM and the installed Google emulator package exposes x86_64 QEMU targets only. ADB listed no attached device. The [official Android Emulator acceleration documentation](https://developer.android.com/studio/run/emulator-acceleration) distinguishes the host/system-image architectures; the standalone [Dart CLI compiler](https://dart.dev/tools/dart-compile) does not offer Android as a cross-compilation target. Do not relabel Linux Dart execution as Android, or infer ARM64 guest execution from the pre-existing AArch64 ELF audit. A separately authorized ARM64 Android shell can run the existing [no-APK ADB probe](ANDROID_STAGE12.md) with its matching ARM64 CPython prefix. Flutter-on-device and packaged Bionic namespace handling still need a separately approved application build. No APK, application/schema/chart changes, or external connections were needed.
