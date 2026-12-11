# Offline FrameTimeline receipt audit

The existing exporter selects one exact process, layer, and window, and checks
trace-import loss before generating app-frame metrics. The optional auditor
recalculates those metrics from **the same CSV export**, verifying a separately
pinned capture envelope and then matching the original receipt exactly. It is
read-only, makes no network request, and does not need the raw trace or an APK.
Keep the trace, CSV, capture envelope, and original receipt in private storage.
The small audit report omits the package name, layer name, raw timestamps,
device settings, and raw trace SHA. Nothing is automatically sent elsewhere.

Create a local envelope with exactly four keys: `capture` is the existing
FrameTimeline capture settings JSON; `frames_csv_sha256` is the trusted export
hash; `surface_kind` is `non-surfaceview` only where independently established;
`timebase` is `perfetto-trace-clock-ns`. Record its SHA-256 independently before
comparing:

```sh
PYTHONPATH=quant_lab python -m runtime_probe.android_frame_receipt_verify \
  --export /private/frames.csv --envelope /private/envelope.json \
  --receipt /private/receipt.json --envelope-sha256 INDEPENDENT_SHA256
```

- **SurfaceView or uncertain layer:** stop. The
  [official FrameTimeline reference](https://perfetto.dev/docs/data-sources/frametimeline)
  marks SurfaceViews unsupported; a report from a surrounding activity does
  not stand in for a chart on a different surface.
- **Clock:** use boundaries previously associated with the same trace clock.
  Nearest timestamps, wall-clock gestures, camera time, and application clocks
  do not establish synchronization. The auditor merely validates the declared
  scope and repeatability; it cannot verify the association or export origin.
- **Metrics:** app-frame slice duration and distinct linked display tokens
  are not actual physical presentation frequency or touch-to-present time.
  Touch-to-present and UI/raster utilization remain null. The auditor cannot
  prove synchronized input, actual display presentation, matching chart
  workloads, or physical parity with TradingView.
- **Fixture scope:** tests are synthetic. A successful audit is receipt
  consistency only, not hardware or trace attestation.
