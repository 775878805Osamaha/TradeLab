# Pine v6 compatibility in TradeLab Quant Lab

Current scope: [Stage 6 evidence](PINE_STAGE6_EVIDENCE.md). This bounded
Python diagnostic runtime does not replace Flutter, AHV10 or risk policy.

| Surface | Implemented and locally tested | Partial / not verified |
| --- | --- | --- |
| Language | Block functions, overloads, named arguments, tuples, typed methods, conditional/switch expressions, scoped history, selected initial-na type inference | Full Pine grammar, qualifier solver and native overload validity |
| Collections | Bounded arrays, maps and fixed matrices, UDT references, alias-preserving snapshots with memoized UDT copies and supported rollback | Field-level varip, full reference history, native loop and intrabar behavior |
| TA | Core MA/RSI/ATR, MACD, TR, Supertrend, dynamic extrema, DMI (ADX is output 3), BB, variance, stdev, WMA, ROC, linreg, valuewhen/barssince/cum and math.sum | No separate ta.adx claim; VWAP/VWMA/HMA/MFI, additional dynamic lengths and broad native numeric parity |
| MTF | Explicit fixed closed feeds, tuples, requested functions/TA, lower_tf, safe uniform-lag compound requests, diagnostic lookahead, explicit-feed HA and bounded request receipts | Nested or realtime requests, inferred calendars and native HA/SMT parity |
| Time and symbol | Explicit metadata, aligned chart-resolution sessions in explicit or exchange IANA zone, fixed UTC and observed same-resolution time/time_close; strict grouping by supplied session windows | No inferred holiday/provider schedules, full calendar alignment or native session clipping |
| Graphics and alerts | Headless drawings, chart points, tables, trace/GC/rollback, plot and fill, local alerts | Native drawing/realtime parity, external alerts and Flutter rendering |
| Strategy | Historical paper market orders, on-close/next-open, single entry, reversal, commission/slippage, trade getters, one partial stop/limit bracket; isolated limit/stop/stop-limit matcher and explicit math.round_to_mintick, opt-in proven non-marketable fractional protective stops | Stop/limit entries and stop-limit not integrated as general Pine commands; overlapping OCA, other native off-tick order semantics, realtime fills and Bar Magnifier |
| Research | Forecast CRPS/regime scoring, causal baselines and synthetic 550-cell grid; archived isolated Kronos CPU probe | No verified training cutoff, no profit claim, no holdout exposure |

Archived TradingView evidence covers 48 standalone probe values and 104 fields
under one conditional TA/MTF probe, not broad Pine parity. Fractal has two
configurations on the same archived window only. Forever still emits
additional events. AHV10 compiles without modifying its pinned original, but
the 297-bar captured overlap runs with the verified offline stop profile; native trade parity does not yet pass.
See [Stage 4](PINE_STAGE4_EVIDENCE.md) and [Replay reference](REPLAY_REFERENCE_2025-12.md).
