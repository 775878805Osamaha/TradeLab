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
