# Pine runtime boundary: Stage 9 host prototype

This directory is isolated from Flutter, the chart, approved market sources, risk and live execution. It uses the actual current Python Pine interpreter. One Linux launcher starts it as a Python worker; another uses a C executable and the CPython embedding API to run the same worker. Both run offline. The service prototype is local JSON over stdio, not an HTTP or network latency test. The embedding prototype uses the host CPython shared library; it is **not** a native Pine rewrite or an Android build.

```sh
python -m unittest discover -s quant_lab -p test_contract.py -v
PYTHONPATH=quant_lab python -m runtime_probe.benchmark --bars 5000 --repeats 5 > /tmp/pine-runtime-adapters.json
# Use --no-embed when matching CPython development headers and a C compiler are unavailable.
```

## Draft contract (wire version 1)

One UTF-8 JSON object per line (maximum 16 MiB); one response per valid frame. This is a batch protocol: send complete warm-up in the same request, state is not shared between requests, and the returned replay cursor is an observation, not a serialized checkpoint or resume token.

- **Input:** `version`, `script` (Pine source, ≤64 KiB), `inputs` (scalar overrides), `context` (`symbol`, `timeframe`, `mode`: historical/replay/realtime, `statement_budget`: 1,000–10,000), `updates` (≤100,000 snapshots), and `response` (summary or events).
- **Market data:** update rows are **[openUtcMs, closeUtcMs, open, high, low, close, volume, confirmed]**. Session gaps are legal, but overlap/duplicate closed bars and incomplete realtime sequences followed by a different bar are rejected. Intrabar updates repeat the open and close times with revised OHLCV; only realtime admits an unconfirmed update. No network data is pulled. No supplemental multi-symbol feeds are wired in the prototype.
- **Output:** version, success, source/output SHA-256, local elapsed timings, and replay cursor (mode, number of updates, index, last confirmation and last committed open time). SHA-256 commits to chronological observations and final drawing state, excluding timings. Event output is limited to 256 updates and includes plots, alerts, logs, visuals, strategy snapshots/fills retained by the engine on confirmed updates, and the interpreter's bounded drawing trace plus final visible geometry. Decimal broker quantities and prices remain strings; undefined engine state remains null. This is simulation only, not a live order route or a general-purpose Android API.
- **Diagnostics:** validation, compile, runtime and frame errors are distinct, with an update index and source location where available. The failed engine instance is discarded. The shell runner applies a subprocess timeout to controlled benchmark runs. Input caps and interpreter instruction budgets are **not** an OS sandbox or sufficient to expose this prototype to arbitrary scripts on a public endpoint.

## Comparison scope

Benchmarks use the same synthetic sample and requests for both adapters, compile and run the current interpreter, require identical output digests across repeats, and report every sample. One-bar process wall time is a startup proxy, not a standalone startup test. Historical and Replay advance once per bar; realtime simulates each bar with two updates. Step percentiles exclude serialization; total wall includes child startup, work and JSON transfer. Linux `ru_maxrss` is process-lifetime peak RSS. Launcher size excludes shared libraries, the Python environment, the app and packaged dependencies. Child CPU is from process accounting and has limited resolution on short runs. No result demonstrates TradingView parity.

Host testing cannot establish Android RAM, app download size, battery drain, cold Activity launch, or multi-indicator responsiveness. Dart/Pine-native runtimes require independent implementations plus common reference tests; no Dart SDK was detected. An Android device/emulator test should exercise the same contract using closed and live snapshots, feed backpressure and process-failure recovery, then repeat on low- and mid-tier hardware (with Wi-Fi disabled for local candidates). Track APK incremental footprint only after authorization to build. No runtime selected for production here.

### Recorded host run

Linux x86_64, Python 3.12, five separate cold processes per adapter/workload (sequential, alternating order). Every output digest matched between adapters and across repetitions. Figures below are medians across runs, with p95 taken within each run and then median across those p95s.

| Workload | Python IPC wall / step p95 / RSS | C + embedded Python wall / step p95 / RSS |
|---|---|---|
| 1 historical bar | 60.6 ms / 0.134 ms / 15,616 KiB | 69.4 ms / 0.134 ms / 17,152 KiB |
| 5,000 historical bars | 476.8 ms / 0.135 ms / 16,896 KiB | 566.3 ms / 0.153 ms / 19,584 KiB |
| 5,000 Replay bars | 467.9 ms / 0.138 ms / 17,152 KiB | 549.4 ms / 0.147 ms / 19,584 KiB |
| 5,000 live bars (10,000 updates) | 921.0 ms / 0.153 ms / 18,660 KiB | 1,034.6 ms / 0.156 ms / 21,052 KiB |

The paired host run establishes behavior across two transport/launcher options. It does not establish why the runtimes showed different performance, a production winner, or performance on a phone.

## Stage 10: native FFI boundary

`native.h` defines a C ABI (version 1); `native.c` builds as a shared
library linked to CPython 3.12 and calls the same interpreter and version 1
wire contract. It accepts a single bounded UTF-8 JSON body (no stdio framing),
without market access, sockets, or Android dependencies. This is not connected
to the chart or its current interpreter.

- Initialize once from the native host using absolute, app-owned CPython home
  and module directory paths. The standalone mode ignores Python environment
  variables and disables site import, signal handlers, and bytecode writes.
  The host-Python test uses the existing interpreter with two null arguments.
- Each isolated batch has a single-use opaque job. Run it on a worker thread
  or background isolate. The caller owns input; the library owns output until
  job destruction. After a job returns, the caller must copy the result and
  join any cancellation/status traffic before freeing the job. Do not retain
  a pointer past the object's lifetime. Do not unload the native library or
  finalize its standalone interpreter while jobs can execute.
- A second thread can request cancellation. The interpreter checks before
  validation, after validation, before each bar, and before output. A
  cancellation that wins the completion race returns status `TL_CANCELLED`
  and no partial plots, orders or replay state. This is cooperative at bar
  boundaries; JSON decoding, validation, compilation, and evaluation of a
  single bar are not interrupted mid-operation.
- A malformed envelope or Pine error returns the ordinary structured
  version-1 JSON error. Transport/internal-bridge failure returns a distinct
  native status with no output. In both cases, issue a fresh job to restart
  from the supplied warm-up series. This does not prove that a mobile app
  could recover from a native process crash; that requires worker-process
  isolation rather than only an isolate.
- The Linux tests compile the actual shared library with strict compiler
  warnings enabled, compare outputs to direct Pine, exercise cancellation
  and reuse after errors, and launch independent CPython bootstrap in a
  fresh process. The no-network test rejects Python socket creation; it is
  not an operating-system network sandbox.

```sh
PYTHONDONTWRITEBYTECODE=1 python -m unittest discover -s quant_lab/runtime_probe -t quant_lab -v
```

For Android bring-up, cross-compile the C source for each chosen ABI against
that ABI's matching CPython headers and shared library, package the matching
offline standard library and app-owned engine modules, and bootstrap paths
before opening any jobs. Then run the same hash comparisons and cancellation
tests on-device, in airplane mode, and measure startup/RSS/latency independently.
No Android SDK, emulator, device, APK build, or CPython Android packaging was
verified in this host run. CPython still uses its process GIL; several jobs
do not imply parallel Pine evaluation. The in-process demonstration is not a
sandbox for user-supplied untrusted scripts in production.
