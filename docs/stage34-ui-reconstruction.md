# Stage 34: isolated UI reconstruction, no APK

Native TradingView Android is the reference of record. The publisher
[Google Play listing](https://play.google.com/store/apps/details?id=com.tradingview.tradingviewapp)
provides chart and watchlist structure references, but its device-framed
marketing images are not eligible for pixel or temporal alignment. The
four Stage 33 original chart PNGs and 61 exchange-symbol Data Window rows
remain the bounded historical chart reference. The rows are visible historical
quotes, not a device feed or a substitute for native capture. The previous 103
grid matches do not prove this full-screen layout or the native app.

| Milestone / feature | Code and user route | Verified scope and open gate |
|---|---|---|
| Preview 33/34 shell | main_preview34.dart, preview34_shell.dart, preview34_ui.dart. Watchlist, Chart, Settings; no Pine-lab launcher. | Seven actual Linux renders at 393×780 logical pixels, DPR 2, light English and dark RTL Arabic. Shell controls are custom; legacy dialogs/components still exist. Device geometry and full localization unverified. |
| Markets and symbol search | preview34_shell.dart, preview34_symbol_picker.dart, preview34LoadMarket | Fresh, independent read-only Binance books; failed quote clears and is not substituted. Host capture is intentionally offline. No natural disconnect/recovery qualification or <5 s claim. cTrader remains off. |
| Chart palette and labels, Stages 31–34 | pine_workspace_chart.dart, pine_viewport_gesture_pane.dart, pine_viewport_witness_chrome.dart | Window-size right axis fits observed BTC prices, avoids current-price collision; time text constrained at edge. Fix applies only to expanded preview. Original OHLC/rounded displayed volume used for host witness. Older host proof showed painter ignored wire colors; no engine semantics changed. Current-price countdown omitted on closed candles. |
| Drawing, scale and motion, Stages 24–34 | Preview chart controls | Horizontal line, trend, rectangle, edit/select/delete; regular/log/inverted scale and fit. Linux real pointer verified selection, manual scale, fit and delete. Protected reveal fence. Fibonacci, channels, full tool palette and native gesture parity open. |
| Editor, Stages 33–34 | pine_code_editor.dart, pine_strategy_editor.dart, in-chart script catalog | Real Linux search/replace/undo/redo, brace/indent assist, line numbers and existing hints/compiler error jump. Opaque IDs, conservative title/kind inference, typed input override form. Native editor parity, complete declared-input metadata and generic file import/export open. |
| Pine, execution, diagnostics, Stages 1–34 | preview34_session.dart, preview34_strategy_results.dart; Chart → Results | Real Linux C/CPython/Dart fixture. Only complete receipts; paginated trades and fills, realized P/L, equity, close-only drawdown. No general native parity or Flutter Android approval. Engine FPS is not presented FPS. Window diagnostics remain experimental. |
| Private cases, Stages 8–34 | preview_strategy_intake.dart and preview_strategy_library.dart | Owner-only named selection. AHV10 imported-short-HTF and broker contract, Fractal lookahead, Forever source and 100k cells are open. No bypass, no bundled source. |
| Replay, Stages 14–34 | in-chart scrub, UTC date, step, pause, rate; PineEmbeddedReplay and PineReplayPlayback | Serialized seeks, context fence and no access ahead of cursor; 4096-bar UI limit unchanged. Advanced index still authenticated. Source acceptance remains open for complete 638 anchors and optimized capture/binding from Flutter. 4,170 exact moves and Linux 102.122 s index build are prior results, not new Android claims. |
| cTrader isolated authorization | previous Stage34 candidate, unmounted | No accounts used, no live orders. Needs authorized independent provider/client/signing/return flow and two-app Android validation. |

Historical per-feature links and blockers: [master matrix](../quant_lab/pine/MASTER_ACCEPTANCE_MATRIX.md),
[preview integration gap audit](stage34-integration-gap-audit.md) and
[previous acceptance map](stage34-preview-acceptance.md).

## Next native evidence, not a build authorization

Capture matching Android app versions, raster dimensions, text scale, orientation,
locale, theme, chart symbol/venue, timeframe, data, zoom and visible range.
Lossless screenshot comparison must report each measurable fixed landmark against
the 1-pixel gate, with occluded, missing and ineligible regions accounted for.
Measure text and anti-aliasing separately. Timestamp viewport movement, pan,
pinch, axes, long press, drawing and panel transitions on identical inputs
where possible. Report actual display presents, dropped frames and touch-to-present
separately from engine frame times. Physical Android was not run for this
reconstruction. No APK marker, production chart, main branch, risk controls,
resource cap, trading authorization or Holdout changed.
