# TradeLab engineering workstreams
Integration only. Evidence is recorded against exact commits. “Open” includes work
that has unit or Linux evidence but has not met its full acceptance criteria.
No progress percentage. The installed Preview 36 is not the integration baseline.

| # | Workstream and existing evidence | Next integrated deliverable | Uses / acceptance gate |
|---|---|---|---|
| 01 | UI reconstruction: bilingual Watchlist, inspector and saved reports have CI coverage. Android parity open. | Complete a navigable chart-to-tools-to-inspection route, not isolated restyling. | 02–04; compare Arabic/English light/dark flows to approved TradingView Android captures; actual device evidence when authorized. |
| 02 | Advanced chart: price scales, original candle inspection and Compare render paths exist. | Synchronize shared gestures and restore source/time selection across viewport changes. | 04, 09; deterministic viewport cases; no lost exact timestamp; compare Android touch/frame traces. |
| 03 | Drawing tools: Path/Polyline geometry and interior-point editing exist. | Complete point order, style/lock, restore and undo as one workflow; extend to other validated tool families. | 02; preserve coordinates, anchors, scope and chart type; widget controls and undo/redo. |
| 04 | Chart types: Range, Renko and Footprint verified on bounded inputs. | Trace displayed values back to admitted trade IDs, preserve gap and prefix semantics. | 02, 09; integer/decimal oracle, no fabricated ticks, Android gestures remain a separate gate. |
| 05 | Pine v5/v6: real compiler/runtime, tuple warmup, ranked arrays and matrix operations tested for supported scope. | Expand generic semantics together with runtime, state restoration and diagnostic coverage. | 06–08; compile both versions, lookahead/rollback, causal native/runtime comparisons; no broad parity claim. |
| 06 | Complex strategies: supported fixtures exist; broader confluence not accepted. | Validate confirmed multi-timeframe/multi-symbol behavior and preserve original strategy semantics. | 05, 09; same data, init, signals, executions and no future leakage; no private source/Holdout disclosure. |
| 07 | Deep Backtesting/Tester: observed curve points and development fixtures exist. | Exercise engine-backed pause, resume and exact checkpoints as one inspectable route. | 05, 09; continuous Pine/broker/checkpoint state and exact outputs; Android 100,000-bar cap unchanged. |
| 08 | Replay/Paper: previous device receipts include 638 anchors / 4,170 transitions; new cursor validation in CI. | Preserve authenticated cursor and order state under backward seeks, recovery and cancellation. | 05, 07, 12; reproducible state, no future data; automated paper off, no real routes. |
| 09 | Market data: public Spot receipts and archive gap diagnostics; complete ingest not established. | Close qualified source-to-storage-to-chart workflows with gaps explicit. | 02, 04, 06–08; verified manifest, UTC, no synthetic fill, separate histories by market type. |
| 10 | cTrader: read-only context handling and test gateway; end-to-end owner self-link open. | Verify stale context cannot surface after controller/session changes; qualify self-link without current delegation. | 09, 12; SCOPE_VIEW only, simulated lifecycle tests; no broker consent or hosting changes. |
| 11 | Quant Lab: real Pine compile proof and guarded local draft/intent metadata in queue; seven autonomous roles not operational. | Join registry + bounded research queue and independent audit receipts, not invented agent runs. | 05–10, 12; immutable evidence, no Holdout, honest offline metrics, no execution permission. |
| 12 | Performance/security/integration: separate mandatory Flutter jobs; no recent Android performance claim. | Integrate isolated worktrees through exact ref/CI gates; collect evidence per platform. | All; exact SHA, both Flutter functional jobs, Python/render/gateway, prior acceptance not lowered. |

Parallel lanes own disjoint code paths. Publish only on the integration branch, with
an exact expected ref and a non-force update. Record the baseline, changed behavior,
fixtures, test counts/failures and limits per batch. Screenshots or timing on Linux
are not Android or TradingView parity. No APK without explicit approval.
