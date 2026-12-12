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

### Phase 16: local script workspace (opt-in)

Mount `PineWorkspacePreview` explicitly, supplying the existing app-owned
offline `PineRuntimeService`, an app-private `PineWorkspaceStore` file, and the
symbol/timeframe/candles already available to the caller. This widget is not
registered in any application route and does not modify the production chart.

- The store saves Pine source, local ID/title, lane kind, enabled flag and
  scalar input overrides using a bounded, versioned JSON file and atomic
  replacement on Android/Linux. Use one store owner per file. Invalid data
  fails closed and is retained; no market data or execution state is stored.
- The manager evaluates up to four enabled scripts using the existing pool
  with separate lanes. It drops stale generations on edits, context switch
  or cancellation, and isolates one lane's compile error. Replay-compatible
  calls submit only the supplied cursor prefix. Returned chart runs can use
  the existing marker/drawing adapter without running Pine twice.
- The paper panel uses confirmed, post-fill broker receipts, preserves decimal
  values, and shows fills, closes and a time-scaled equity curve. It does not
  infer intrabar drawdown or send orders.
- The current event interface remains capped at 256 updates per batch.
  This editor doesn't retain a realtime engine or reuse replay checkpoints;
  this is not a long-window Strategy Tester or an Android build.

Linux acceptance (no Flutter packaging or APK):
```bash
TRADELAB_DART="$(command -v dart)" PYTHONPATH=quant_lab \
  python -m unittest runtime_probe.test_stage16_app_workspace -v
```

### Isolated Workspace → Chart journey

The opt-in workspace composes successful historical/realtime batches as a single
candle surface using the same price/time transform for each drawing and order
fill overlay. Mixed lanes are refused; chart drawings are inert and failures in
one lane do not suppress validated siblings. This is a desktop diagnostic view,
not the production chart or a TradingView parity witness.

With a matching persistent Playback binding it instead renders the current,
confirmed worker frame and the revealed candle prefix only. Step back to zero
empties the surface. The persistent frame represents only the cursor's
drawings/plots/fills; the separate historical run contains the full confirmed
strategy report. The batch evaluator refuses Replay without an explicit prefix.
A changed symbol, timeframe, market data or saved script retires the old host
binding before any new frame is displayed.

Index check counts are displayed while working, but the completed verified
count appears only after the worker's terminal authenticated success. Recheck
opens a new isolated child for the same host-owned plan. Cancellation or a
context change does not publish a successful or partial result as completed.
