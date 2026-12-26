# Stage 34 integration gap audit

This is the Stage 33 source-and-evidence baseline, before integrating Stage
34. “Present” below does not imply a launchable route, Android validation,
TradingView parity or approval for production. No test account, market feed,
phone diagnostic JSON or private source is distributed here.

| Capability | Present in Stage 33 | Not yet integrated or accepted |
| --- | --- | --- |
| Application shell | Isolated Android preview has its own install identity and local storage, and exposes the existing chart/account shell. | Pine controls and causal Replay are separate destinations, not a single normal chart journey through the app shell. No production change. |
| Pine v5/v6 | Local embedded service and workspace store; copied/imported Pine can run on real candles in the isolated workspace. The owner verified the v6 EMA smoke on a physical handset. | This does not validate the full language, persistent overlays, chart-wide run controls or error navigation. Check plot metadata→bridge→painter for configured colors, rather than trusting the language evaluation or the EMA smoke. |
| UI/renderer | Stage 33 isolated chart witness includes candles/rulers/volume, crosshair and gestures. Desktop image comparison used bounded native references. | Full-screen chart, adaptive OHLC/labels and overlay placement remain separate visual parity work. Existing lab scroll layout and browser/motion evidence do not certify on-device gestures or touch responsiveness. |
| Embedded Android Replay | Owner-only fixed path and authenticated local index protocol. Preview UI creates the embedded worker from the active workspace and chart series, with an explicit 4,096 visible-candle bound and no supplemental feeds in this action. | The large Linux causal replay runs and 638-point host index are not the Android UI correctness or speed gate. Need screen transitions, session restart/verify/cancel, and device latency acceptance against the unchanged limits. |
| Local strategies | Headless audited fixtures for AHV10, Fractal and Forever exist outside the ordinary UX. | No bundled private source. AHV10 supplemental session-partial input is not covered by the current fixed-timeframe preview import contract; Fractal causal acceptance cannot allow future lookahead; Forever exceeds standard execution ceilings. Expose precise availability or diagnostic status, not selectable scripts that silently truncate/change semantics. |
| Runtime performance | Bounded Linux capture/seek, compiled tape/binder, optional direct-capture and TA candidates, and archived model comparisons exist. | Do not promote an optional prototype or transplant host acceptance into Android. Keep physical 4,170/4,170 seek threshold, 638 exact anchors and cold-time target separate. |
| Broker behaviors | Prior scoped offline Pine simulation includes position/reservation and order-specific tests. | Not a general intrabar TradingView match. No user-facing live order path, and no change to trade/risk rules. |
| Feed resilience | Real read-only market path and isolated Binance recovery trials. | Injected failures and recovery timings are not proof of natural outages or approved low-latency recovery. Keep production source selection unchanged. |
| cTrader | Existing shipped flow supports legacy callbacks. Stage 33 engineering preview does not register them and overrides the connection action. | Separate preview client and verified return origin/signer must be approved/verified before enabling read-only preview OAuth. Do not inherit production credentials or fall back to its custom scheme. |
| Android telemetry | Preview reports Flutter build/raster/span timings and sample count/window-derived engine FPS, and main-process RSS. | No measurement of physically presented FPS, compositor drops, touch-to-present latency, separate worker RSS or validated thermal state in the original preview. These require identity, clock/capture method and measurement scope; use “unavailable” where a separate Android process or supported sensor does not exist. |
| Android release evidence | Stage 33 was signed and built for isolated ARM64; owner launch and one real-candle EMA overlay smoke add practical evidence. | Revised user journey, replay, screen layout, capability flags, read-only account linking and performance require a new, separately approved Android build and controlled physical tests. An APK is not authorized by this audit. |

References for previous measured bounds: [Stage 32 evidence](../quant_lab/pine/PINE_STAGE32_EVIDENCE.md)
and [master acceptance matrix](../quant_lab/pine/MASTER_ACCEPTANCE_MATRIX.md).
Source boundaries: [preview shell and lab](../flutter_app/lib/engineering_preview/main_preview33.dart),
[operation metrics](../flutter_app/lib/engineering_preview/preview_operation_metrics.dart),
[embedded Replay](../flutter_app/lib/pine_runtime/pine_embedded_replay.dart),
and [isolated OAuth gate](../vercel-gateway/PREVIEW34_CTRADER_AUTH.md).
