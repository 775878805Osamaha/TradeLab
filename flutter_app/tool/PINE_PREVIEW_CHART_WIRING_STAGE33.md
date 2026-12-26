# Engineering Preview chart activation

The existing workspace and application chart are unchanged by default.
The isolated APK can explicitly enable `fullChartWitness: true` in
`PineWorkspacePreview`; a direct `PineWorkspaceChart.replay` route passes
`fullWitnessLabel` containing its already selected symbol/timeframe.
The preview renderer uses original revealed time/price and reported source
volume only. Missing volume is hidden; no source estimates or fallback feed
substitution. Calendar grid and volume are behind a transparent candle/overlay
layer, and the higher preview pane gives axis labels and drawing controls room.
Endpoint editing, deletion, inertia, and existing axis gestures/crosshair are
available together. Renewing only chrome does not reset navigation; changing
context and rewinding a reveal still fence incompatible selection.

The host-only `tool/pine_preview_chart_wiring_stage33.dart` renders actual
workspace Replay, including ordinary path, enhanced light/dark, rewound
prefix and unknown-volume suppression. It uses synthetic rows and does not
claim TradingView parity. It records no market data, device ID, or credentials.
Compile and run with the same offline Flutter frontend-server and
`flutter_tester` workflow as `PINE_PIXEL_QA.md`. Three 786×1080 captures
produce real Skia output on Linux, not touch, Android or timing acceptance.

For a handset receipt, mount the opt-in content-free
`PinePreviewDiagnosticsPanel` on the actual isolated lab/Replay route,
ask the user to sample and optionally share metrics only, and separately
verify present latency via Android FrameTimeline where authorized.
Do not collect script text, screen recordings, candles, account/session
information, or identifiers as automatic diagnostics.
