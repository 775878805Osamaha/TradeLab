# TradeLab Preview 34 integration acceptance

Branch: `integration/ai-quant-lab`. Base: Stage 33 closeout
`12c7685e3e1a639e73748bee7c10f688cbf3d96f`.
The owner confirmed a real handset launch and Pine v6 EMA 20 on BTCUSDT in
the earlier ARM64 Preview 33. This smoke does not establish compositor FPS,
touch-to-present, current preview behavior, or physical whole-app acceptance.

| Area | Stage 34 implementation | Still required |
| --- | --- | --- |
| Shell | An explicit Preview 34 entrypoint mounts the actual TradeLab shell with a substituted chart tab. The production entrypoint still constructs the original chart. | Separately approved signed handset build. |
| Chart flow | Closed Binance bars load without waiting for Pine. The same chart tab hosts Pine and Replay, reversible fullscreen, and results. Causal Replay only paints a verified prefix. Selection, departure and replacement retire stale work. | Handset narrow/landscape, performance, and TradingView comparison; not equivalence for all resolutions. |
| Renderer | Existing wire metadata now informs unambiguous Pine plot color, alpha and suppression instead of a fixed teal. Compact OHLC and plot bounds are isolated presentation changes. | Expanded native screenshot and actual handset tests. |
| Editor | Line numbers, syntax styling, bounded vocabulary suggestions, local generated IDs, and diagnostics. Offline results only from validated confirmed receipts; index/debug/telemetry remain Advanced. | Full language-server parity, actual handset keyboard and gesture journey. |
| Private intake | AHV10, Fractal and Forever appear as local file intents. No private script ships or uploads; local fixture preview does not overwrite the saved library. | Complete AHV10 needs certified partial-session feeds and market/broker semantics. Fractal future lookahead remains unsupported in causal Replay. Forever exceeds existing guards. |
| Replay | Existing 4,096-bar preview bound, no supplemental feeds in this UI mode. Verified local indexing when the host supports it. No host timing threshold or runtime limit changed. | Actual Android lifecycle, persistence, seek/load performance, and full 4,170/638 acceptance for a changed release candidate. |
| Android telemetry | Opt-in, bounded Window FrameMetrics and thermal status alongside Flutter timings and main-process memory. No conflation of observer callback misses with compositor drops. | Display presentation/drop trace, calibrated touch-to-present, and separate RSS only for an actual distinct worker process. |
| cTrader | Unmounted candidate requiring distinct preview client, exact signer and verified HTTPS App Link. No preview OAuth added to the active navigation. | Route approval, provider state round-trip, durable single-use store and two-app handset proof before enabling. |
| Tests / release | Host acceptance and explicitly opt-in physical Android profile journeys are separate. | No new APK built, no main merge, and no change to market sources, limits, risk or live trading. |

See [Stage 33 integration gaps](stage34-integration-gap-audit.md) for the
before-change audit, and [physical Android QA targets](../flutter_app/tool/engineering_preview/PREVIEW34_DEVICE_QA.md)
for a later approved device run.
