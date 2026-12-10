# Pine preview / offline FFI integration

This module adds a real Dart client for the local Pine C ABI. It is not
registered in the application, does not render or replace the existing chart,
and does not load prices or send orders. The editor is opt-in and its caller
must supply trusted installation paths and independently validated candles.
For UI use, explicitly import `pine_editor_preview.dart`; the core barrel
is Flutter-free so that the same application code runs in a host test.

- `PineRuntimeService.start` initializes CPython outside the UI isolate,
  with 1–4 persistent workers and an admission queue of 0–8 jobs.
- Submission is bounded and the active job stays owned until result/drain.
  Cancellation suppresses late output, queued tasks are removed without
  crossing FFI, and closing drains before isolate shutdown. Handle-owned
  native buffers are copied before ownership is released.
- Native validation/compile/execution errors are separate from transport
  status and carry Pine line/column if available. A bad request doesn't
  contaminate the next batch. A native process crash is not recoverable
  through Dart isolates: production requires process isolation and a
  device watchdog before accepting arbitrary scripts.
- `PinePreviewController` invalidates stale editor results and truncates both
  chart data and sealed supplemental data at the Replay cursor. This is
  batch recomputation, **not** resumable or incremental Replay.
- Typed chart snapshots support historical, Replay and realtime data
  revisions. The active wire v1 won't promise realtime *strategy* evaluation
  when the corresponding Pine engine rejects it.
- Wire **v2** is selected only for explicit caller-supplied sealed fixed
  minute/second supplemental feeds, up to eight overlays and 100,000 total
  feed rows. Version 1 remains unchanged. No feed can end after the batch
  cursor. Version 2 refuses realtime feeds, calendar frames, duplicate
  contexts and malformed market data; research guard still rejects unsafe
  `lookahead_on`. No network or provider behavior is implied.
- `PinePreviewOutput` exposes actual plots, paper ledger presence, shape
  geometry, colors and width metadata independently of the production chart.
  It is a result inspector, not proof of pixel rendering or live parity.

There is no application registration, Android ABI packaging, approval to
build an APK, trading/risk wiring, or device performance claim. The host
Dart tests compile the repository C bridge and compare actual application-path
outputs with direct Python interpreter digests. The widget test runs on the
Flutter no-APK CI workflow.
