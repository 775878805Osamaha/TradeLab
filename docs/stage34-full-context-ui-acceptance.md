# Stage 34 acceptance: dedicated Replay lab and independent UI upgrades

Scope: integration preview only, started from e6f9eee8cea318a3fd73be408d2bb3ad83e06c9e.
No APK/build request, production merge, resource/risk change, live order,
private data approval, or cTrader activation.

| Area | Current evidence | Still required |
|---|---|---|
| Shell and settings | Owned route with keyboard-safe draggable/snap panel, focus and system back; explicit theme/language selection, clear search and localized advanced menu. Reduced-motion preference removes panel transitions/snapping. Actual Linux views. | Native font and pixel geometry alignment and the remaining non-owned/Material-derived controls. Host transition durations are design choices, not TradingView measurements. |
| Drawing | Whole-body chart-space translation, original sparse bar identity semantics, one undo per gesture, solid/dashed/dotted strokes. Seven bounded editable Fibonacci percentages and labels; strictly ordered, finite and nonduplicate, projected through market-price scale. Tested state/causal fences on host; same series and engine remain. | Pair recordings of body and handle movement on Android, including arbitration, speed, and rendering while panning in log/inverted views. Native geometry is not inferred from Linux. |
| Strategy Tester | Owned panel chrome and controls, separated validated summary/equity/ledger with exact financial values. Linux Arabic dark/English light and causal rewind clearing the visible stale ledger. | Physical target and matched ledger/plot native comparison. |
| Replay | [Executable synthetic full-context host](stage34-full-context-synthetic.md): signed scope, exact 11,481-row/638-anchor shape, bounded storage, corruption rejection and causal recovery, cancellation/resume, wrong-context and future-data tests. | No bridge to Flutter or new app capacity. Approved private context and keys/IPC isolation, then 4,170 exact transitions and ARM64 p99 <500 ms / cold <10 s. |
| Pine file workflows | SAF exact-byte export read-back now required for success, bounded import, explicit failure warnings and Arabic filename suffix fix. Host Kotlin/JVM and Linux/mocked SAF. | Real Android picker and provider failure handling after authorization of a device build. Pine v5/v6 closure and private AHV10 / Fractal / Forever parity not requalified. |
| Forever resources | [Options and gates](stage34-forever-resource-strategy.md): separate worker isolation and representation from semantic live-cell charge. Keep current admission and resource bounds. | Real-model profiling and independent proof before any change to liveness or admission. |
| Motion and measurement | Existing pointer gestures plus host motion controls. [Offline Perfetto receipt validator](../quant_lab/runtime_probe/ANDROID_FRAME_RECEIPT_VERIFY.md) recalculates eligible exports and fails closed for unsupported layers/timebase. | Real target-layer presents, input-to-frame association, worker/main memory, thermal and loss coverage. No raw trace or physical outcome is asserted. |
| Market and authorization | One bounded diagnostic path on the same official Binance public route. [Prior cTrader candidate](stage34-ctrader-registration-proposal-ar.md) still disabled, accounts only, independent domain not used. | Prove proxy/network remediation on authorized environments while preserving freshness. Verify cTrader origin ownership, client, signer and scope separately; no registration or secret transfer. |

## Minimal matching capture request for the owner

1. A light and dark native screenshot of **BTCUSDT (Binance), 5m, UTC** at a
   manually noted same visible range. Show price/volume axis and OHLC.
2. One short native screen recording on that view: pan, pinch anchored on
   a visible candle, release, long-press/crosshair, then drag a drawing body
   and a handle. No private scripts, account data, or notifications.
3. Native watchlist (including sort), symbol search/category, settings,
   chart type and interval sheets in **Arabic and English**. Record app
   version, pixel dimensions and system font scale; same values for compared
   TradeLab captures.
4. Native Pine editor and library where available, Strategy Tester
   overview/equity/list and Replay controls using public sample data.
   If a surface is absent or needs an unapproved entitlement, mark it
   unavailable rather than providing a web or synthetic replacement.

A screen recording can show visible displacement; without independently
associated input/compositor timestamps it does not give touch-to-present.
Original Stage33 TradingView stills remain reference evidence for their
recorded desktop/data-window scope only. New portrait host imagery and those
original PNGs are not pixel-registered and are not a full-screen parity pair.
