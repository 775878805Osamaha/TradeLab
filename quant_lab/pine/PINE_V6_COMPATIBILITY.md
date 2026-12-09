# Pine v6 compatibility in TradeLab Quant Lab

Current scope: [Stage 5 evidence](PINE_STAGE5_EVIDENCE.md). This bounded
Python diagnostic runtime does not replace Flutter, AHV10 or risk policy.

| Surface | Implemented and locally tested | Partial / not verified |
| --- | --- | --- |
| Language | Block functions, overloads, named arguments, tuples, typed methods, conditional/switch expressions, scoped history, selected initial-na type inference | Full Pine grammar, qualifier solver and native overload validity |
| Collections | Bounded arrays, maps and fixed matrices, UDT references, alias-preserving snapshots and supported rollback | Field-level varip, full reference history, native loop and intrabar behavior |
| TA | Core MA/RSI/ATR, MACD, TR, Supertrend, dynamic extrema, DMI (ADX is output 3), BB, variance, stdev, WMA, ROC, linreg, valuewhen/barssince/cum and math.sum | No separate ta.adx claim; VWAP/VWMA/HMA/MFI, additional dynamic lengths and broad native numeric parity |
| MTF | Explicit fixed closed feeds, tuples, requested functions/TA, lower_tf, safe uniform-lag compound requests, diagnostic lookahead, explicit-feed HA | Nested requests, realtime merge, partial sessions/calendar, full sparse feeds, native HA/SMT parity |
| Time and symbol | Explicit metadata, aligned chart-resolution sessions in explicit or exchange IANA zone, fixed UTC time and time_close | Native session clipping, calendar resampling, holiday/provider schedules |
| Graphics and alerts | Headless drawings, chart points, tables, trace/GC/rollback, plot and fill, local alerts | Native drawing/realtime parity, external alerts and Flutter rendering |
| Strategy | Historical paper market orders, on-close/next-open, single entry, reversal, commission/slippage, trade getters, one partial stop/limit bracket; isolated limit/stop/stop-limit matcher | Stop/limit entries and stop-limit not integrated as general Pine commands; overlapping OCA, native off-tick order semantics, realtime fills and Bar Magnifier |
| Research | Forecast distribution scoring and causal baselines; isolated Kronos CPU probe | No verified training cutoff, no profit claim, no holdout exposure |

Archived TradingView evidence covers 48 standalone probe values and 104 fields
under one conditional TA/MTF probe, not broad Pine parity. Fractal has two
configurations on the same archived window only. Forever still emits
additional events. AHV10 compiles without modifying its pinned original, but
the full market and trade checks do not yet pass.
See [Stage 4](PINE_STAGE4_EVIDENCE.md) and [Replay reference](REPLAY_REFERENCE_2025-12.md).
