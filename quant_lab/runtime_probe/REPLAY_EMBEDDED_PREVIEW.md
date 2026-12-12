# Engineering Preview embedded Replay

This optional transport for the isolated engineering app calls the same
CPython `ReplayProtocol` through additional C ABI v1 entry points. An
preview bridge must be built with `-DTL_ENABLE_EMBEDDED_REPLAY=1`; existing
CLI/default bridge export lists remain unchanged. An independent replay handle owns one mutable protocol and excludes concurrent
calls. Dart dispatches bounded JSON to a background worker isolate; the
native output is decoded, structurally checked and sealed while its job is
still alive. A context switch, disposal or timeout retires the lane, sends
cooperative cancellation to the active native job, waits for the actual
native return, and only then deallocates the job and session. There is no
Android `Process.start`, external endpoint, data file import, network I/O,
or new recording path.

Preview-only scope: 1–4096 chart rows, at most eight admitted active/queued
operations, at most 16 MiB per encoded message, and the existing Python
validation, script, step, graph and checkpoint limits. The deadline is
cooperative: no unsafe forced kill/free of a thread that may still be inside
CPython. A native crash can terminate the entire isolated app. It is not the
separate-launcher production process architecture, not persistent disk
Replay and not the authenticated 638-anchor phone benchmark. No production
workflow, risk policy, market data source or storage quota is changed.

Linux C/CPython/Dart acceptance: first/open and 9 forward/backward cursor
values with a Unicode indicator and a paper strategy matched standalone
Python CLI frames and drawings exactly. Independent handles did not share
state; an expired command could not publish, active/queued close fenced
results, and a fresh handle could reopen. Run:

```sh
cd quant_lab
TRADELAB_DART="$(command -v dart)" python -m unittest \
    runtime_probe.test_stage33_embedded_replay runtime_probe.test_native -v
```

APK and native library load, profile traces, refresh-rate budgets and
physical Android ARM64 execution require independent on-device evidence.
