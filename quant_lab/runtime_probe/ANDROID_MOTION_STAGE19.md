# Android motion evidence (Stage 19)

This no-build diagnostic uses the official
[Perfetto FrameTimeline](https://perfetto.dev/docs/data-sources/frametimeline)
data source, which requires Android 12+. The earlier Android 7 emulator
cannot provide it. Verify the chart layer actually exposes frame data on
the target; a missing layer, ambiguous data or unsupported SurfaceView
does not count as passing. HWUI gfxinfo collection is a separate proxy.

Use an explicitly authorized device with the isolated candidate and the
comparable TradingView chart already installed/configured. Keep the
workload, market-data fingerprint, viewport, DPR, refresh rate, orientation,
theme, OS build, animation scale and thermal band equal within each comparison.
Record the operator's exact gesture plan and hash it: for each case include
normalized start/end points, finger count and paths, timing/dwell and device
input mechanism. Use the same named fixture on both apps. Test horizontal
and vertical pan, pinch, double tap, long press, crosshair, price/time axis
drag, post-release inertia, drawing drag, symbol/timeframe switch, and Replay
seek/step. Run each case idle, with multiple indicators, during index
preparation, and during the fixed market update sequence, as applicable.
Do not compare traces that differ in workload or gesture plan.

Capture one focused gesture per trace. Start the next command from the
repository and execute the planned gesture on the already prepared chart
during the 12-second window. The analyzer rejects nonzero trace-loss/input
errors or common buffer-loss counters. Identify explicit start/end timestamps from the trace
in its clock domain. The command starts diagnostics only; it does not install
an app, issue input, or change an app setting.

```bash
"$ADB" -s "$AUTHORIZED_SERIAL" shell perfetto --txt -c - \
  -o /data/misc/perfetto-traces/tradelab-private.pftrace \
  < quant_lab/runtime_probe/android_motion_19.pbtxt
"$ADB" -s "$AUTHORIZED_SERIAL" pull \
  /data/misc/perfetto-traces/tradelab-private.pftrace private.pftrace
sha256sum private.pftrace
PYTHONPATH=quant_lab python -m runtime_probe.android_frame_timeline \
  --trace-processor "$OFFICIAL_TRACE_PROCESSOR_SHELL" --trace private.pftrace \
  --settings pinned-gesture.json --new-output private-analysis
```

`pinned-gesture.json` contains `settings` (the same condition keys as the
[HWUI gesture snapshot](ANDROID_GESTURE_FRAME_EVIDENCE.md)), `package`
(exact process e.g. package ID), `layer` (the exact captured chart surface),
`start_ns`, `end_ns`, and `trace_sha256`. Keep raw traces private: scheduling
traces can include information about other running processes. Remove the
scratch device trace after successful pull and verification where appropriate.

The analyzer uses one exact app and one exact layer. It records dropped and
late rows, Perfetto's jank-reason counts, frame duration tails (with sample
floors), and distinct display tokens per bounded window. This last metric
is labeled as such: it is not an unconditional display refresh-rate reading.
Touch-to-present and attributable UI/raster load remain null without a
verifiable input→render join and OS thread attribution. Use gaze/video or
an instrumented trace with explicit input tokens for touch latency, and do
not infer those metrics merely from an app frame's time. Keep measurements
for 60 Hz and 120 Hz separate. None of the parser/capture fixture tests
constitutes measured device motion or parity.
