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

### Optional host-only Backtest control witness

Linux test builds may explicitly define `TL_ENABLE_HOST_BACKTEST_CONTROL`
with embedded Replay. This macro is rejected for Android; ordinary ABI 1
builds export neither control function and keep the existing call signature.
The wire format does not accept a pause field or command.

The trusted host can obtain a nonzero `tl_job_backtest_control_token` only
after the live job reports admitted nonterminal progress. That process-local,
nonreusable token plus the still-owned job handle is required by
`tl_job_set_backtest_paused`. Zero, another job's token and retired jobs fail
closed. The host must join run and control calls before freeing the handle,
like the existing cancellation API. Success means a pause/resume **request**
was recorded, not that the worker has reached a safe boundary.

The worker polls only at the existing nonterminal progress cadence; no
partial receipt escapes, the original wall clock continues and cancellation
wins final job publication. This is not a persisted checkpoint or Android/UI
capability. The compiled regression uses a synthetic sealed archive and
demonstrates exact resumed output, stale token rejection, cancel without an
output buffer and deadline without a receipt.

The optional state symbol distinguishes a pending pause from a pause actually
observed at a worker boundary and from a pending resume. The Linux-only Dart
owner wrapper takes a still-owned Replay session handle, allocates its own
one-shot job, executes it in a standalone Dart isolate, and retires the job
only after that isolate returns. Old or already-retired jobs cannot be
controlled through that wrapper; cancel remains irreversible. The standalone
Dart/FFI test is opt-in via an existing Dart executable in
`TRADELAB_STANDALONE_DART`; it uses an owned temporary authenticated archive,
not Flutter, Android or device evidence.

A lifecycle owner should stop polling and call the Dart owner's `close()`
before destroying its Replay session. Close requests cancellation only for
a still-active job and waits for isolate retirement; duplicate closes share
one future. The pointer is cleared before that future resolves. A retained
terminal state distinguishes a complete receipt, native cancellation with
no buffer, typed Backtest deadline with no receipt, and other failures. A
late close cannot overwrite the native result that already won publication.

The existing `PineEmbeddedReplay.start` Linux host launch can now opt into
`startControlledDeepBacktest`. It returns null without enqueuing if the
optional host symbols are unavailable. Its returned operation controls only
its own active job; a queued operation is not yet controllable. A regular
Backtest and a controlled Backtest share the same bounded queue, command
deadline and session disposal. Host timeout remains an operation-level
`TimeoutException`, and the owned native job records cancellation because
the host timer retired it; a worker-reported deadline remains distinct.
The application does not wire this experiment to a Preview button.

The returned host operation exposes a retained `state` and broadcast
`changes` for one queued/running/retired job. Each subscription first
receives the retained snapshot and then future changes, without replaying
history. A subscriber attaching after retirement gets one terminal snapshot
and completion. Its confirmed count
is the newest sampled nonterminal worker acknowledgment, not final receipt
coverage. A pause request is distinct from worker-confirmed pause. Terminal
state is emitted after joining native retirement, closes the stream without
waiting for listeners, and distinguishes launcher timeout from user cancel.

A queued controlled operation can be canceled before it owns any native job.
It reports `cancelQueued` immediately, stays in its bounded FIFO slot until
that turn retires, then reports `cancelled` with no worker dispatch or
progress. Duplicate cancel and pause requests on that entry are rejected.
This does not cancel the preceding operation or fault the session; ordinary
queued jobs still run in order.

When the operation owner explicitly cancels a running controlled Backtest
and ABI 1 confirms cancellation with no buffer, the launcher first stops its
deadline and progress timers, then retires the old Replay handle before
releasing the FIFO. This applies only if no ordinary command has dispatched
on that handle, including generation-zero archive Replay. Eligible follow-up work gets a new
handle whose Python bootstrap independently mounts the same authorized source.
This is a fresh run, not checkpoint resume after cancellation. A host timeout,
disposal, progress callback error or other transport fault does not use this
recovery. Failed replacement still preserves the cancellation and leaves the
launcher faulted.

The Preview driver binds the optional host control only to the current run's
cancellation token. This uses the same launch, progress and receipt checks
as the ordinary path. Android/default ABI returns no capability and keeps
the existing run/cancel UI. An opted-in Linux host exposes Pause only after
a nonterminal worker acknowledgment, distinguishes a pending request from an
acknowledged pause, and detaches on cancellation or retirement. Pause is
in-process only; it does not persist a job or extend its deadlines.

A signed archive Preview can advertise checkpoint confirmation only after
the mounted source and owner-provided checkpoint store are admitted.
The optional capability reply pins the archive and series. The current
verified displayed frame (not the requested timestamp alone) supplies the
digest for Save. The worker recomputes it before capture or publication.
Older workers may still read Replay, but the protected Save action is hidden;
it does not fall back to a timestamp-only persistence request.

An optional authenticated reopen capability is separate from Save. It does
not claim any checkpoint exists. Preview never auto-opens a saved point:
the explicit Reopen action uses the shown verified close as its ceiling.
Admission requires an exact previously signed checkpoint under the same
archive, strategy and input identity. There is no fallback to clean-origin
evaluation and no writes. A failed or unsupported reopen leaves the last
verified display alone; an older worker that only supports Save is unchanged.
