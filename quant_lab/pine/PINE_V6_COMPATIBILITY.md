# Pine v6 compatibility in TradeLab Quant Lab

Current scope: [Stage 8 evidence](PINE_STAGE8_EVIDENCE.md), [Stage 7 evidence](PINE_STAGE7_EVIDENCE.md), building on [Stage 6](PINE_STAGE6_EVIDENCE.md). This bounded
Python diagnostic runtime does not replace Flutter, AHV10 or risk policy.

| Surface | Implemented and locally tested | Partial / not verified |
| --- | --- | --- |
| Language | Block functions, overloads, named arguments, tuples, typed methods, conditional/switch expressions, scoped history, selected initial-na type inference | Full Pine grammar, qualifier solver and native overload validity |
| Collections | Bounded arrays, maps and fixed matrices, UDT references, alias-preserving snapshots with memoized UDT copies and supported rollback, reference-only graph traversal with unchanged validation limits | Field-level varip, full reference history, native loop and intrabar behavior |
| TA | Core MA/RSI/ATR, MACD, TR, Supertrend, dynamic extrema, DMI (ADX is output 3), BB, variance, stdev, WMA, ROC, linreg, valuewhen/barssince/cum and math.sum | No separate ta.adx claim; VWAP/VWMA/HMA/MFI, additional dynamic lengths and broad native numeric parity |
| MTF | Explicit fixed closed feeds, tuples, requested functions/TA, lower_tf, safe uniform-lag compound requests, diagnostic lookahead, explicit-feed HA and bounded request receipts | Nested or realtime requests, inferred calendars and native HA/SMT parity |
| Time and symbol | Explicit metadata, aligned chart-resolution sessions in explicit or exchange IANA zone, fixed UTC and observed same-resolution time/time_close; strict grouping by supplied session windows, hashed native capture windows with validated stitching | No inferred holiday/provider schedules, full calendar alignment or native session clipping |
| Graphics and alerts | Headless drawings, chart points, tables, trace/GC/rollback, plot and fill, local alerts | Native drawing/realtime parity, external alerts and Flutter rendering |
| Strategy | Historical paper market orders, on-close/next-open, single entry, reversal, commission/slippage, trade getters, one partial stop/limit bracket; isolated limit/stop/stop-limit matcher and explicit math.round_to_mintick, opt-in proven non-marketable fractional protective stops and one-ULP non-marketable bracket target cleanup; opt-in evaluation/post-fill broker receipts and strict evidence comparison; opt-in flat on-close equity sizing in a same-currency zero-cost profile; opt-in margin ledger/thresholds with seven native TVC:GOLD probe configurations, eight matched executions and 216 matched state fields | Stop/limit entries and stop-limit not integrated as general Pine commands; overlapping OCA, other native off-tick order semantics, general margin priority across symbols/costs, realtime fills and Bar Magnifier |
| Research | Forecast CRPS/regime scoring, causal baselines and synthetic 550-cell grid; archived isolated Kronos CPU probe; pinned causal sampling interface reuses real CPU Kronos paths across 550 synthetic cells | No verified training cutoff, no profit claim, no holdout exposure |

Archived TradingView evidence covers 48 standalone probe values and 104 fields
under one conditional TA/MTF probe, not broad Pine parity. Fractal has two
configurations on the same archived window only. Forever still emits
additional events; the developing-vs-sealed ETH audit does not establish native Replay causality. AHV10 compiles without modifying its pinned original, but
the Stage 7 same-origin 11,298-bar diagnostic ran with opt-in offline profiles. Stage 8 adds native-calibrated experimental liquidation handling without changing default execution. See Stage 8 evidence for the ordered trade comparison and unresolved fields.
See the [master acceptance matrix](MASTER_ACCEPTANCE_MATRIX.md) for cross-component gates.
See [Stage 4](PINE_STAGE4_EVIDENCE.md) and [Replay reference](REPLAY_REFERENCE_2025-12.md).

## Stage 9 acceptance gate

The historical row and ledger receipts are now executable with SHA-pinned
private fixtures and the 87 workbook inputs, separated for the unchanged
source and the observer. See [Stage 9 evidence](PINE_STAGE9_EVIDENCE.md) and
the [master acceptance matrix](MASTER_ACCEPTANCE_MATRIX.md). The full native
Strategy Tester workbook covers a longer period than this replay; its equity
and drawdown are not claimed as matched. There is no new native Replay parity.
