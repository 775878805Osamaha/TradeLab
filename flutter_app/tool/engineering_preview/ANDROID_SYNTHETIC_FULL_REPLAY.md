# Preview-only Android full-context Replay

**Default remains off.** The existing Preview 33 build request/CI is unchanged.
No APK construction or Android device run qualifies this change. Do not use
original records, private strategies, live data, or Holdout in this path.

For a separately approved future Android 13 ARM64 Preview 34 candidate, a
trusted builder must opt in to both existing host preparation scripts:

- Append `--full-replay` to `tool/engineering_preview/compile_native.sh` after
  the existing NDK, CPython prefix and products arguments.
- Append `--full-replay` to `tool/engineering_preview/prepare.py` with the
  existing arguments and use the Preview 34 entrypoint with the Dart compile
  define `TRADELAB_SYNTH_REPLAY_ANDROID=true`.
- Verify the isolated application ID is `com.tradelab.engineeringpreview34` and signing is independently approved; it must not replace Preview 33.
- Verify the generated manifest declares only the non-exported
  `:full_replay` process for this service; verify the JNI library, exact
  Python payload digest and default-gate absence. No change to production.

Flutter only gets a random transport generation and bounded NDJSON. The
preview Activity passes anonymous pipe FDs to the non-exported service using
Binder. Both sides check app UID for the Binder messages and the Activity
rejects early when the service or JNI is absent. The service refuses to start
outside its expected dedicated process. A second START is rejected, its FDs
are closed, and no prior frame is reused. The Activity waits only a bounded
time for a Binder acknowledgement. Closing the UI lease drops its FDs and
unbinds; a finish or crash retires the worker process. The worker alone owns
the HMAC key and replay store in an existing 0700 no-backup app-private
directory; the same app UID is trusted, not a security sandbox. A new worker
must reopen and authenticate state, packs, and bookmark. No user-supplied
path, strategy, secrets, or data cross Binder. No socket/Internet operation is
in the worker. The dedicated CPython path substitutes only the legacy runtime
fingerprint symbol with a domain-separated SHA-256 over the packaged sources
and installed Replay C bindings. No private AHV10 runner or fixture is
packaged, and common checkpoint source bytes and Linux provenance are
unchanged. Android ABI/release gate still needs physical tests.

After separately approved build, record real seek/open latency distributions
and whether worker/app restart restore the bookmark exactly. Exercise first
launch, seek/rewind, cancellation, closing mid-index, foreground/background,
force-stop/reopen, rapid close/reopen, and corrupted pack/bookmark in an approved
test fixture only. Show that stale or rejected frames never reach the chart.
Report Android causal parity, all existing limits and physical timings
separately from Linux JVM/JNI and static ARM64 ELF checks.

## Reproducible device gate (not executed here)

A failed boot in the chart displays a fixed **Diagnostic stage**. For a
follow-up capture, copy the label verbatim (plus Preview build number) instead
of sharing an unrestricted logcat, a screenshot containing quotes/accounts, or
a state archive. The new host preflight distinguishes `appIdentity`,
`androidApi`, `androidAbi`, `packagedJni`, `serviceManifest` and a
closed channel before the native install/Binder transaction. CPython
configuration, initialization, module import and locked workspace are distinct
startup phases. `workerTransport` means the stream ended without reaching a
more specific observable phase; do not infer a root cause from it. Previously
built previews without the diagnostic protocol can show only their generic
message.

For a future separately approved **isolated profile** device test, run
`integration_test/preview34_synthetic_replay_device_test.dart` with both
`TRADELAB_PREVIEW34_PHYSICAL_QA=true` and `TRADELAB_SYNTH_REPLAY_ANDROID=true`.
Prepare the existing pinned runtime and the signed isolated Preview 34 host as
above. Use fresh test storage on an approved test device; do not clear or
replace the owner's installed package for this test. A pre-existing bookmark
means the test stops without overwriting it. No network or market credentials
are needed. This drives the real Android client through launch/authenticated
open, bounded forward/rewind frames, save, retire/reopen without retry delay,
authenticated bookmark restoration, actual prepare cancellation at the first
validated progress event, and post-cancellation seek. It then resumes the
index to completion, retires the worker again, opens a third worker, audits
all 638 persisted authenticated records without rebuilding, verifies an
actually disk-backed seek to 11,481, and rewinds to 1. The v2 receipt exports
only fixed steps and diagnostic stage, the authenticated anchor count after
audit, and whether that first cold-worker seek used an authenticated disk
anchor. It does not export frames, tokens, IDs, production state or device
identifiers. This is a synthetic device integration sample, not the full
4,170-transition run or an Android performance receipt. Preserve the
distinction between this profile run and a manual app/force-stop test.
Neither host nor static test success alone establishes physical Android
acceptance or display/touch timing.

### Optional one-sample worker memory

In an authorized Android synthetic Replay run, tap **Sample worker PSS once**
after the worker opens. No sampling happens automatically. Android's
[`Debug.getPss()`](https://developer.android.com/reference/android/os/Debug#getPss())
runs in the isolated Replay service process, not the Activity. Its result is
shown as a single worker PSS sample in KiB, not RSS, a peak, a production Pine
metric or a trend. Sampling has a small cost and can time out; an absent or
invalid result stays unavailable. Requests and replies are scoped to this
same-UID Binder lease and a single pending request. No PID or measurements are
uploaded, persisted, or included in other diagnostics. Leaving or restarting
the worker invalidates a pending sample and clears the displayed value. Verify
manually on a separately approved physical-device build; a JVM simulation
cannot attest to the operating system's PSS number.


### Owner-visible diagnostic JSON (next authorized Preview build)

On the fixed synthetic Replay pane choose **Copy Replay JSON report**. If the
worker fails, the action is shown next to the stage label even before a
connection is available. It copies locally only on an explicit tap and does
not create a file, upload, or disclose private market data. Retrying keeps up
to 24 ordered events during that pane visit; leaving the pane clears the
in-memory report. At most one manually sampled worker PSS reading is included
and a missing reading is null. No cursor, session key, original exception,
raw reply, stack trace, request ID, PID, paths or candle data are exported.

After an authorized APK is installed on the Samsung device, reproduce the
original failure on the synthetic route and copy the JSON **before exiting**.
If launch succeeds, build/audit, seek backward, restart, resume, and copy the
report. Only a worker-reported cancellation gives a `cancelled` outcome;
`cancel/acknowledged` means the cancellation command was acknowledged, not
that the original operation stopped, while `resultSuppressed` marks that a
late result was not used. Do not use a Linux report as Samsung confirmation.

### Timing scope in the copied report

Completed operation events can include `elapsed_ms`: Flutter monotonic
elapsed time from invocation through acknowledgement or failure. Prepare
and seek include request construction. Missing or out-of-range values are
omitted; zero is possible for sub-millisecond work. A timing on an explicitly
cancelled or suppressed outcome is not a successful operation sample;
`cancel/acknowledged` times only the cancel command. `restart` includes
its nested launch and session open, so do not sum the three records.
No timestamp is exported. Keep the original ordered 24-event report with
the phone test receipt. It is a diagnostic sample, **not** a 4,170-request
performance benchmark, a cold-transition receipt, or a display/latency
trace. Record separate reference workloads before deciding the Android
p99 or cold-start gate.

Stage49 makes the manual PSS sample exclusive of timed Replay operations
from this pane. The bounded report keeps two separate timing facts across
event-window truncation: last confirmed idle close and last confirmed close
requested while a job was outstanding. Neither fact measures bytes freed
or proves cooperative cancellation. Only the worker's terminal cancellation
response marks operation_cancelled. These fields are collected only on demand
and are not Android device evidence until an authorized phone test runs.
