# Android gesture frame evidence (no APK)

This gate adds **per-window Android HWUI timing** to the release QA. It
reads the existing application through Android's official
[`dumpsys gfxinfo <package> framestats`](https://developer.android.com/tools/dumpsys#ui)
and uses the
[AOSP frame definitions](https://android.googlesource.com/platform/frameworks/base/+/HEAD/core/java/android/view/FrameMetrics.java).
No APK, screen input, launch, reset, device setting, or app mutation is performed.
Only take live snapshots from an already running, explicitly authorized app and
ADB device. If the app doesn't export valid HWUI rows for its actual chart
window (possible with a separate Flutter surface), do not use this gate as a
proxy. A suitable
[Perfetto FrameTimeline capture](https://perfetto.dev/docs/data-sources/frametimeline)
can measure the specific compositor layer in a separately authorized run.

## Pin a matching gesture

Use the same physical device and OS/build; confirm refresh stays fixed, keep
the same chart viewport pixels, orientation, theme, animation scales,
thermal/power state, local market fixture, indicator/strategy workload and
starting zoom/position. Save a gesture plan and the measured setup description
before running either side. For each plan record the actual chart window,
one gesture type, start state, normalized viewport coordinates, per-event
pointer ids and monotonic offsets in ms, completion/wait rule and allowed
deviation. Use the same input replay mechanism for both sides. A
controller/test actor executes the plan outside this tool; record its
confirmation that the prescribed motion completed. Capture one short
comparison per independent trial with at least 20 eligible frames (100 if
p99 is requested). Fast/no-redraw actions with insufficient data need a
different instrument, not a lower acceptance threshold.

The analyzer checks equality of these **operator-pinned** setup properties;
it cannot itself verify pointer paths, inputs, foreground attribution,
display rate stability or thermal settings. Check and retain these raw
records alongside the raw traces and output. The ADB path independently
verifies the observed device build matches the declaration.

Example JSON settings (replace sample hashes and values with measurements):

```json
{
  "protocol": "android-hwui-gfxinfo-v1",
  "gesture": "pan_horizontal",
  "gesture_plan_sha256": "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
  "market_fixture_sha256": "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb",
  "workload_sha256": "cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc",
  "device_build_fingerprint": "replace-with-adb-device-build-fingerprint",
  "viewport_px": [1080, 700],
  "refresh_millihz": 60000,
  "animation_profile": "three animation scales=1.0",
  "thermal_profile": "measured nominal thermals with sustained mode off and fixed charging state",
  "input_method": "pinned attributed touch trace",
  "orientation": "landscape",
  "theme": "dark",
  "surface_role": "main-chart"
}
```

```sh
export PYTHONPATH=quant_lab
python -m runtime_probe.android_gesture_frames snapshot \
  --adb "$ADB" --serial "$AUTHORIZED_SERIAL" --package "$AUTHORIZED_PACKAGE" \
  --settings pinned-protocol.json --out before.txt
# Execute exactly one verified gesture plan and capture immediately after settling.
python -m runtime_probe.android_gesture_frames snapshot \
  --adb "$ADB" --serial "$AUTHORIZED_SERIAL" --package "$AUTHORIZED_PACKAGE" \
  --settings pinned-protocol.json --out after.txt
python -m runtime_probe.android_gesture_frames analyze \
  --package "$AUTHORIZED_PACKAGE" --settings pinned-protocol.json \
  --before before.txt --after after.txt > hwui-candidate.json
# If more than one window contributes, pass --window with exact "Window:" text.
python -m runtime_probe.android_gesture_frames compare hwui-reference.json hwui-candidate.json
```

## What it does and does not measure

- Verifies an unchanged, contiguous suffix of the before-capture rolling
  history through its last row. Refuses resets, ring wrap past that anchor,
  mixed windows/headers, duplicates, re-used dumps, and unlike conditions.
- Reports median and qualified p95/p99 of `FrameCompleted - IntendedVsync`
  for ordinary new rows (all nonzero flags excluded and counted), plus
  fraction over one nominal refresh budget. Quantiles use a nearest-rank
  convention, with p95 withheld below 20 rows and p99 below 100.
- This is a HWUI pipeline latency distribution and a budget comparison, not
  displayed FPS, presented or dropped frames, actual compositor jank, UI/raster
  thread utilization, touch-to-photon latency, device battery or a visual
  parity pass. Background draws inside a bounded trial are not attributable to
  the gesture without further app/surface tracing.
- Parser/analysis tests use synthetic frame rows. No live TradeLab or
  TradingView app gesture capture was taken for this stage.
