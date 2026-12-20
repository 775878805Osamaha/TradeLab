# Pine v6 compatibility in TradeLab Quant Lab

Current scope: [Stage 14 evidence](PINE_STAGE14_EVIDENCE.md). This bounded
Python diagnostic runtime does not replace Flutter, AHV10 or risk policy.

| Surface | Implemented and locally tested | Partial / not verified |
| --- | --- | --- |
| Language | Block functions, overloads, named arguments, tuples, typed methods, conditional/switch expressions, scoped history, selected initial-na type inference | Full Pine grammar, qualifier solver and native overload validity |
| Scalar math (v5/v6) | Positional inverse radians `math.asin`, `math.acos`, `math.atan`; four named constants (`math.pi`, `math.e`, `math.phi`, `math.rphi`), constant expressions, finite/na behavior, history/closed requests and historical/Replay checks | Named arguments for these calls, native TradingView execution and Android device comparison not verified; see the [published constants](https://www.tradingview.com/pine-script-docs/en/v4/Release_notes.html/#april-2021), [v5 migration guide](https://www.tradingview.com/pine-script-docs/migration-guides/to-pine-version-5/) and [v6 language reference](https://www.tradingview.com/pine-script-reference/v6/) |
| Collections | Bounded arrays, maps and fixed matrices, exact numeric array sorting and non-mutating sorted indices with a stable local tie order, UDT references, alias-preserving snapshots with memoized UDT copies and supported rollback, reference-only graph traversal with unchanged validation limits | Field-level varip, full reference history, native loop and intrabar behavior |
| User-defined fields and copying (v5/v6) | Named or positional constructions can use declared defaults from admitted built-in bar fields (OHLCV, candle timestamps, index and price averages); `Type.copy(value)` is a shallow copy, sharing nested reference fields. Both durable checkpoint binders initialize compact-object transient state without accepting it from wire. | No blanket acceptance of arbitrary default expressions or new UDT field-level intrabar qualifiers. [TradingView types](https://www.tradingview.com/pine-script-docs/language/type-system/#user-defined-types), [TradingView object copies](https://www.tradingview.com/pine-script-docs/language/objects/#copying-objects) |
| Missing values | Positional `fixnan` retains the last admitted int/float/color (and nullable v5 bool) per call site. Leading missing stays missing, RGBA and large integers are preserved, and v6 booleans are rejected. `nz` handles typed color with transparent default or explicit replacement. Cases cover rollback, durable continuation and a confirmed requested context. | Named forms and native execution parity are not certified. [Missing-value semantics](https://www.tradingview.com/pine-script-docs/language/type-system/#na), [v6 boolean migration](https://www.tradingview.com/pine-script-docs/migration-guides/to-pine-version-6/#boolean-values-cannot-be-na) |
| Named event series | `ta.cross`, `ta.crossover`, `ta.crossunder`, `ta.barssince` and `ta.valuewhen` reuse the bounded causal kernels in both language versions. Reordered named `source` keeps its declared type through a missing sample; RGBA and large integers round-trip through Replay. Verified against 4,096 observations per language version. | Not native TradingView execution parity. [TradingView function FAQ](https://www.tradingview.com/pine-script-docs/faq/functions/) |
| CCI and Williams %R | Named or positional calls for bounded fixed lookback. CCI uses normalized current-versus-mean absolute deviation; Williams %R reads admitted raw high, low and close. Flat denominators remain undefined. Scale normalization avoids finite overflow and Replay preserves the same rolling state. | Sparse CCI observation and undefined warm-up follow documented TradeLab profile, not native Pine pixel/execution parity. [TradingView CCI](https://www.tradingview.com/support/solutions/43000502001-commodity-channel-index-cci/), [Williams %R](https://www.tradingview.com/support/solutions/43000501985-williams-r-r/) |
| TA | Core MA/RSI/ATR, MACD, TR, Supertrend, dynamic extrema, confirmed asymmetric dynamic pivots (active call-site history capped at 5,001 samples), bounded dynamic rising/falling over strictly prior valid observations (local missing and warm-up policy), DMI (ADX is output 3), BB, variance, stdev, WMA, ROC, linreg, valuewhen/barssince/cum and math.sum; fixed-window correlation with pairwise valid samples and named correlation/linear regression, common named calls (MA/RSI/ATR/MACD/WMA/variance); VWMA/HMA/MFI at fixed lengths, explicit-anchor VWAP and weighted bands | No separate ta.adx claim; default-session VWAP, additional dynamic lengths, cross-window, sparse-sequence and cancellation fallback parity beyond the matched 528-field weighted probe |
| Series range and Center of Gravity | Bounded fixed lookback, named or positional v5/v6 arguments; range is max−min and preserves integer arithmetic, COG uses position 1 for the newest observation with a negative weighted ratio. Undefined denominator returns `na`; local windows omit missing observations. Covered by independent arithmetic, realtime rollback and authenticated Replay restore tests. | Dynamic lengths and native sparse/degenerate behavior not verified. [Pine range reference](https://www.tradingview.com/pine-script-reference/v6/#fun_ta.range), [Pine COG reference](https://www.tradingview.com/pine-script-reference/v6/#fun_ta.cog) |
| Nearest-rank series percentile | Fixed bounded non-NA lookback, percentile in [0,100], v5/v6 positional and named arguments, returns a recorded sample converted to float; no interpolation. The isolated Quartile Channel uses 25/50/75 of market close. | Dynamic lengths and sparse native parity not certified. [TradingView nearest-rank reference](https://www.tradingview.com/pine-script-reference/v6/#fun_ta.percentile_nearest_rank) |
| Linear interpolation series percentile | Bounded fixed-length v5/v6 positions or named arguments; both endpoints, convex interpolation, and actual bar windows (an `na` bar stays in the window). Covered by sparse arithmetic, intrabar rollback and authenticated Replay tests. | Dynamic length, full qualifier validation, and TradingView numeric parity of the inclusive rank convention are not certified. [Capture probe](../pine_linear_percentile_probe.pine), [TradingView v6 debugging example](https://www.tradingview.com/pine-script-docs/writing/debugging/) |
| MTF | Explicit fixed closed feeds, uniquely resolved statically shaped scalar tuple-returning UDFs inside historical/Replay lookahead-off requests, tuples, requested functions/TA, lower_tf with named invalid-resolution policy (higher interval returns typed na when requested), safe uniform-lag compound requests, diagnostic lookahead, explicit-feed HA, provider-qualified Replay route, bounded raw realtime observations, sealed positive-lag lookahead-on calculated HTF on fixed grids and closed calculated lower-timeframe arrays on fixed or observed provider edges | Nested or developing calculated realtime requests, nonfixed calculated HTF, inferred calendars, lower_tf currency/positional overloads and broader native HA/SMT parity |
| Sparse requested TA typing (v5/v6) | Lagged confirmed request.security() retains a float result for ta.roc, ta.wma and ta.kcw before any usable sample. Calculated request.security_lower_tf() retains the source-qualified numeric shape of TradeLab's existing ta.mom kernel, including an empty array<int> for an integer source, warm-up, and checkpoint recovery. Confirmed HTF results remain causal in historical and realtime cases. | Native Pine momentum overload/qualifier parity is not certified. [TradingView other timeframes and data](https://www.tradingview.com/pine-script-docs/concepts/other-timeframes-and-data/). |
| Inputs (v5/v6) | Generic `input()` infers constant bool/int/float/string/color and supported chart price-series defaults; `input.source()` supports the eight built-in OHLC/average price series. Both preserve series qualification and sample the executing candle, including confirmed remote reads and Replay. The guided editor offers those sources for simple labeled declarations. | Cross-script outputs and arbitrary source expressions are not linked; complex declarations require source editing; no native parity or Android measurement. [TradingView inputs](https://www.tradingview.com/pine-script-docs/concepts/inputs/) |
| Time and symbol | Explicit metadata, aligned chart-resolution sessions in explicit or exchange IANA zone, fixed UTC and observed same-resolution time/time_close; strict grouping by supplied session windows, hashed native capture windows with validated stitching | No inferred holiday/provider schedules, full calendar alignment or native session clipping |
| Pine diagnostic messages | Positional v5/v6 `log.info`, `log.warning`, and `log.error` accept literal messages or bounded formatted arguments. Execution preserves emission order per frame; warning and error use text prefixes in the existing string-only receipt. Calling `log.error` alone does not abort execution. | No dedicated TradingView Logs pane/filtering, cumulative realtime journal, structured severity wire field, quoted or complex format parity. [v5 Logs documentation](https://www.tradingview.com/pine-script-docs/v5/writing/debugging/), [v6 Logs documentation](https://www.tradingview.com/pine-script-docs/writing/debugging/) |
| Graphics and alerts | Headless drawings, chart points, tables, trace/GC/rollback, plot and fill, local alerts; 576 matched Fractal historical visible snapshots | Native style, GC and intrabar drawing/realtime parity, external alerts and Flutter rendering |
| Strategy | Historical paper market orders, on-close/next-open, single entry, reversal, commission/slippage, trade getters, one partial stop/limit bracket; omitted or empty from_entry for single-entry brackets with no competing transition; bounded flat historical limit/stop/stop-limit entries in the Pine DSL and explicit math.round_to_mintick, opt-in proven non-marketable fractional protective stops and one-ULP non-marketable bracket target cleanup; opt-in evaluation/post-fill broker receipts and strict evidence comparison; opt-in flat on-close equity sizing in a same-currency zero-cost profile; opt-in margin ledger/thresholds with seven native TVC:GOLD probe configurations, eight matched executions and 216 matched state fields | Eight scoped Gold entry probes match; broader instruments and intrabar combinations, overlapping entries/OCA and unscoped multi-entry persistence, other native off-tick order semantics, general margin priority across symbols/costs, realtime fills and Bar Magnifier |
| Research | Forecast CRPS/regime scoring, causal baselines and synthetic 550-cell grid; archived isolated Kronos CPU probe; pinned causal sampling interface reuses real CPU Kronos paths across 550 synthetic cells | No verified training cutoff, no profit claim, no holdout exposure |

TradingView reference evidence is scoped. Archived Forever Replay now has
an executable 157-event parity gate with explicit missing-peer observations;
the 14 old native-run differences remain unresolved. Fractal's historical
63/105, 2/17 and new same-origin 78 event matches are not proof of all-history, drawing
or realtime parity. AHV10's two native workbook windows, 234 and 238 closes,
remain distinct from its partial native state reference. The current
[master acceptance matrix](MASTER_ACCEPTANCE_MATRIX.md) separates these gates
from unimplemented, externally blocked, and unauthorized work.

## Standard derived price sources

The Python engine implements the standard Pine v5/v6 price series `hl2`,
`hlc3`, and `ohlc4` from admitted OHLC only. The same selected candle is
used in normal chart history, sealed requested series and bounded explicit
live observations. No candle is re-aggregated and no exchange source is
substituted. The development suite checks named/dynamic history, lookahead
rejection, failed-future suppression, realtime confirmation, and authenticated
Replay reopening on public synthetic candles. This does not qualify external
input sources, default-session VWAP, a private strategy, or full TradingView
parity. Definitions: [TradingView chart information](https://www.tradingview.com/pine-script-docs/concepts/chart-information/).

## Typed positional `ta.valuewhen`

The local runtime preserves the source's inferred type through initial
missing occurrences: integer timestamps and values are not converted to
floating point, and color occurrences preserve RGBA. The bounded event
window commits only at bar close. v5 keeps a missing boolean result
distinct from `false`; v6's boolean source result cannot be missing.
Synthetic tests cover unconfirmed rollback and authenticated Replay
checkpoint reopening. This does not claim native TradingView capture,
full qualifier checking, or new named-argument support.
References: [TradingView example using integer time and float price](https://www.tradingview.com/pine-script-docs/language/variable-declarations/),
[TradingView v6 boolean migration details](https://www.tradingview.com/pine-script-docs/migration-guides/to-pine-version-6/#boolean-values-cannot-be-na).

### Matrix fill and reverse

Local Pine v5/v6 execution now accepts function/method matrix fill over an existing rectangular ID (whole matrix or positional half-open row/column bounds), and row-major reversal without reshaping. A UDT initializer keeps its original reference ID in each selected cell. Intrabar rollback journals the old storage before either operation. Tests exercise malformed ranges, typed slots, persistent aliases and a v5/v6 compiled script. This is bounded local coverage, not certification of every matrix overload, named argument, or real-time Pine program. [TradingView matrix reference](https://www.tradingview.com/pine-script-docs/language/matrices/).

### Stateful volume series (v5 and v6)

- `ta.obv` and `ta.pvt` read the cumulative series in the active chart or
  admitted request-feed context. Both advance once per committed candle,
  independently of branches and user-function call sites. Provisional updates
  start from the prior committed value. Replay checkpoint retention uses the
  existing bounded cumulative state codec; there is no new history cap.
- The [TradingView OBV](https://www.tradingview.com/support/solutions/43000502593-on-balance-volume-obv/)
  and [PVT](https://www.tradingview.com/support/solutions/43000502345-price-volume-trend-pvt/)
  contributions are used. The first unobserved contribution and a prior-zero
  PVT denominator produce `na`; a prior-zero bar does not reset the accumulated
  balance. TradingView-native initial seed equivalence is not established.
- Added named `source, length` for `ta.mfi` and `ta.vwma` without changing
  their numeric kernels. Independent finite-history, provisional update,
  UDT-field shadowing, rewind, and prior-confirmed HTF fixtures are in
  `quant_lab/test_pine_volume_series.py`. The HTF fixture explicitly uses
  `(ta.obv + 0)[1]` and does not certify unoffset or every remote context.

### Weighted smoothers across v5 and v6

- `ta.alma(source, length, offset, sigma, floor=false)` applies a normalized
  Gaussian over a fixed admitted lookback. It accepts `length` in 1–10,000,
  `offset` in 0–1, positive finite `sigma`, and a boolean `floor`. Narrow
  kernels preserve their closest samples instead of zeroing all weights.
- `ta.swma(source)` uses four chronological weights: 1, 2, 2, 1, divided
  by 6. ALMA and SWMA preserve position: a missing sample yields no result
  until the complete window no longer contains it. The existing HMA kernel
  also accepts its named `source` and `length` arguments.
- [TradingView ALMA reference](https://www.tradingview.com/support/solutions/43000594683-arnaud-legoux-moving-average/)
  and [Pine v6 SWMA reference](https://www.tradingview.com/pine-script-reference/v6/#fun_ta.swma).
  Independent formula, positional gaps, open-bar updates, and Replay rewind
  tests are in `quant_lab/test_pine_weighted_smoothers.py`; this is not a
  TradingView-native comparison or a claim for dynamic lengths.

### True Strength Index across v5 and v6

`ta.tsi(source, short_length, long_length)` returns the bounded Pine ratio
(−1 to +1), not the standalone chart indicator's ×100 display percentage.
It computes a long EMA followed by a short EMA for both the signed source
change and its absolute value. Both lengths use the existing fixed 1–10,000
bound. This emulator's first-finite EMA initialization is used. A zero
absolute smoother or a missing adjacent sample yields `na`; missing
changes freeze the smoothers and never bridge a gap. Vendor warm-up,
missing-data behavior, and names for named arguments are not certified.

References: [TradingView TSI formula](https://www.tradingview.com/support/solutions/43000592290-true-strength-index/)
and [Pine ratio and display example](https://www.tradingview.com/pine-script-docs/visuals/levels/).
Independent exact-rational tests in `quant_lab/test_pine_tsi.py` cover
provisional revisions, rewind, and prior-confirmed higher-frame requests.

### Chande Momentum Oscillator in v5 and v6

`ta.cmo(source, length)` accepts positional and named inputs and a fixed
existing lookback of 1–10,000. It returns 100 times the difference between
gains and losses divided by their sum, from the last `length` adjacent
price changes. A missing source invalidates that positional window and a
flat denominator yields `na` in the local profile. The scaled calculation
keeps opposite extreme finite prices admissible and preserves ordinary
exact integer deltas without first rounding them to double.

Formula: [TradingView Chande Momentum Oscillator](https://www.tradingview.com/support/solutions/43000589109-chande-momentum-oscillator-cmo/).
`quant_lab/test_pine_cmo.py` checks independent exact gain/loss calculations,
prior-confirmed higher-frame projection, open-candle revisions, and Replay
rewind. TradingView's native behavior on incomplete windows is not certified.

### Variable Momentum and Rate of Change in v5 and v6

`ta.mom(source, length)` and `ta.roc(source, length)` accept named or
positional arguments and series lengths up to 5,000. Literals and
input-qualified lengths keep the existing fixed-kernel limits. The local
series path uses the value at the exact evaluated call-site offset; missing
source values are not compacted, and ROC is undefined for a zero denominator.
See [scope and checkpoint verification](../../docs/tradelab-pine-variable-momentum.md).
Native TradingView output around missing inputs is not yet certified.

### True Range function uses the adjacent confirmed candle

The positional and named `ta.tr(handle_na)` function now uses the same prior
confirmed chart close as the `ta.tr` variable, including within conditionally
invoked functions. A skipped call site cannot substitute an older close.
When the prior close is unavailable, `handle_na=true` returns high minus
low, while `false` returns `na`. This does not change the underlying
Supertrend or DMI algorithms. The confirmed context is isolated during
realtime revisions, Replay restores, and prior-confirmed requested feeds.
See the [Pine built-ins reference](https://www.tradingview.com/pine-script-docs/language/built-ins/).

### Calculated higher-timeframe lag across observed session edges

For the already admitted historical and Replay observed-session format,
`request.security(symbol, timeframe, expression[n], lookahead=barmerge.lookahead_on)`
with a positive offset evaluates child rows only through the selected
earlier requested candle's **actual close**. A shortened active candle
cannot run or poison an earlier confirmed value just because it closes on
the same chart candle. The feed's existing offset and gap rules are used;
there is no new live observed-session scope, inferred calendar or fill.

`quant_lab/test_pine_observed_htf_cutoff.py` includes an intentionally
failing array expression on an unselected shortened candle and checks that
it fails only when that candle is selected, plus independent [1]/[2] and
gapped projection references and exact Replay continuation after restore.

### Chart-context volume flow and PVI/NVI (v5/v6)

`ta.iii`, `ta.nvi`, and `ta.pvi` are chart-derived `series float` values
over admitted OHLCV. III is the signed per-bar close location multiplied by
actual volume; a zero price range produces `na`. The positive and negative
volume indices start at 1 and change by the relative close move on strictly
rising and falling volume respectively. Ties do not change either index.
Each index keeps only the previous committed volume and its running scalar;
provisional recalculations use the same committed baseline until the bar closes.
These variables are available in proved, positively offset HTF expressions;
this does not relax the admission checks for other request modes.

Sources: [Pine v6 language reference](https://www.tradingview.com/pine-script-reference/v6/)
and [v5 namespace migration table](https://www.tradingview.com/pine-script-docs/migration-guides/to-pine-version-5/).
Independent rational-oracle and checkpoint tests cover synthetic inputs and
checksummed Binance Spot OHLCV; no native TradingView capture is claimed.

### Matrix inspection

The local v5/v6 compiler and runtime accept namespace and method calls for
`matrix.is_square`, `is_binary`, `is_zero`, `is_identity`, `is_diagonal`,
`is_antidiagonal`, `is_symmetric`, `is_antisymmetric`, and `is_triangular`.
These inspect admitted numeric matrices without mutating them. Shape-only
`is_square` is constant-time; other checks charge the existing update budget.
TradeLab conservatively reports no positive numeric structure claim for an
empty matrix or a matrix with missing elements. These boundaries are locally
tested, not a TradingView parity claim. `matrix.is_stochastic` remains outside
this slice. See the [matrix documentation](https://www.tradingview.com/pine-script-docs/language/matrices/#inspecting-a-matrix).

### Matrix averages and modes

The v5/v6 compiler and offline runtime accept `matrix.avg(id)` and
`matrix.mode(id)`, including named IDs and equivalent receiver methods.
They scan numeric cells without mutating the matrix, following the existing
array reduction conventions for missing values and mode ties. Average
returns a float; mode preserves numeric element type. Empty/all-missing
inputs return typed `na`; all-distinct samples return the smallest value. Work is
charged before each scan against the existing statement budget. See
[TradingView's matrix calculations documentation](https://www.tradingview.com/pine-script-docs/language/matrices/#element-wise-calculations) and the [function reference](https://www.tradingview.com/pine-script-reference/v6/#fun_matrix.mode).
Tests cover an independent oracle for 4,096 rectangular matrices, v5/v6
warm-up typing, provisional rollback, and Replay checkpoint continuity.
No native TradingView or Android execution comparison is claimed.

### Matrix median

`matrix.median(id)` and the receiver method in Pine v5/v6 accept numeric
matrices, ignore individual missing cells, return typed `na` without samples,
and sort only a temporary copy under the existing statement budget.
The midpoint uses exact arithmetic prior to conversion to the matrix's
numeric element type. TradeLab truncates fractional integer midpoints toward
zero; this edge convention has not been compared in TradingView.
See the [Pine function reference](https://www.tradingview.com/pine-script-reference/v6/#fun_matrix.median).

### EP38 requested-context scalar inputs (v5 and v6)

Calculated requests can reference previously declared, unshadowed, immutable
scalar inputs and supported context-free scalar expressions derived from
them. The requested worker reconstructs just the needed dependency chain
from source and uses the original input IDs, defaults and overrides. It does
not import chart values, mutable state, price-source inputs, or a caller's
position state. Chart and requested bars/indicator histories remain separate.
Confirmed-offset analysis can account for scalar captures alongside lagged
requested fields. Unoffset HTF lookahead remains fail-closed. Durable Replay
restores the request using the same source-derived dependencies.

The private AHV10 candidate reproduced the missing identifier and now
compiles without changing the strategy source. This is not full strategy
runtime qualification. Its unoffset daily-open request is still blocked by
the causal guard. No results or parity claims are made for that revision.

### 05C: bound market grid for ordinary historical protective brackets

A standard chart with an explicitly supplied instrument tick no longer needs
the optional research flags for the covered single-entry, zero-fee, zero-slippage,
on-close absolute bracket. A resting protective sell-stop trigger maps down
to the first legal sell tick and a resting buy-stop trigger maps up; raw
trigger and fill remain separate. A resting limit's binary float noise is
normalized only within **one ULP and one millionth of one tick**, with the
normalized price still away from the mark. Explicit fractional limits, raw
off-grid OHLC, ambiguous/marketable off-grid stops, costs, competing or
relative exit variants do not gain that permission. Strict tests and optional
research semantics remain covered. This is an offline simulator rule only.

The unmodified private AHV10 fixture previously rejected an absolute
protective stop on closed bar 19; the first measured stop was a material
fraction of a tick, not machine noise, and its paired limit was on grid.
The extended local reference compares accepted strategy receipts on verified
Binance BTCUSDT/ETHUSDT historical files. It does not install a new Android
package or prove TradingView parity for that dataset.

### 05D: execution costs on bound protective brackets

The standard-chart, bound-tick, on-close single-entry absolute-bracket path
applies the same resting stop/limit grid rules with or without fees and
slippage. The order matcher applies adverse slippage to eligible market/stop
fills (not to resting limits) and the broker charges the configured fee on the
actual executed notional. Tests pin long/short trigger direction, untouched
adjacent bars, fill prices, fees and ledger profit independently. Instrument
prices and off-grid pending entry orders remain strict. The earlier opt-in
zero-cost path, unqualified brackets, limits materially outside the grid,
same-bar uncertain execution and other unqualified profiles are unchanged.
