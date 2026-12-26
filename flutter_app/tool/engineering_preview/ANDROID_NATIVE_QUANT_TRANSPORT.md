# Native Quant Desk transport: source and device acceptance gate

The Flutter MethodChannel is `tradelab.preview.quantResearch`. It uses the
existing Binder/PFD transport and an opt-in, non-exported
`PreviewQuantResearchService` in `:quant_research`. There is no separate
application. The service must match the installed host's package and process;
the UI checks the ARM64 ABI, SDK >= 28 and the exact packaged JNI and SQLite
library filenames before beginning worker admission. Only the audited host
mode should declare this service; a normal Replay-only host stays unchanged.

- `preflight(null)`: fixed `ready` or classified local denial, without
  installing the runtime or binding a service.
- `launch(null)`: a generation token after CPython successfully opens the
  app-private research bridge. The same-UID service validates the generation
  and dedicated bound process; no paths, secret, provision or caller UID are
  selected by Flutter. Failures use a fixed stage vocabulary.
- `send({generation, line})` and `receive(generation)`: one pending read and
  write, bounded UTF-8 newline framing, 32 KiB including line terminator.
  Replay still has its original 1,024-byte write limit.
- `close(generation)`: drops pipe descriptors to unblock reads and gives the
  existing cooperative worker loop its teardown interval. A new claim cannot
  reuse a retiring Binder; it waits for confirmed death, otherwise it is
  quarantined. A process killed mid-research is recovered from the durable
  SQLite job at its next explicit reopen, not automatically restarted.

The dedicated process uses one admitted worker, background thread priority,
a cumulative 120-second CPU hard limit inherited by worker threads, a
180-second wall-clock claim timeout, and a 256 MiB sampled PSS limit
(2-second interval, with Debug.MemoryInfo fallback). PSS is not a hard
allocation limit: allocations between observations can briefly exceed it.
No limits are set on the shared Flutter or Replay worker process. Startup
retirement and JVM/ABI checks do not prove runtime performance on a device.

`verify_android_research_jni.sh` compiles the existing native engine plus its
research-aware JNI library using the official pinned NDK and CPython prefix,
compiles Kotlin service/transport against Android API 33 and the Flutter
Android engine jar, verifies JNI symbols and runs the JVM private-directory
gate. It does not invoke Gradle, dex, package signing, installation, or an APK
build. Commands compile source; they do not execute Binder IPC on Linux.

## Required Samsung witness after separate build approval

1. Verify install identity, manifest, package signature, ARM64, Runtime ZIP
   integrity and actual `import sqlite3` against the released native package.
2. Navigate Quant Desk, verify an app-admitted private archive and saved Pine
   strategy, start a job, observe progress and deliberate pause/resume.
3. Retire or kill only the worker during a run; confirm it reopens paused,
   explicitly resumes safely, and reopens the completed report without replay.
4. Exercise app route closure with pending IPC and concurrent worker claims;
   verify failed/retired generation signals never unlock a live owner.
5. Measure PSS/CPU/time and chart responsiveness separately; repeat Pine and
   the Replay 638 state / 4,170 transition acceptance matrix as applicable.
6. Confirm the deployed package does not change cTrader's read-only admission,
   signing keys or trading permissions.
