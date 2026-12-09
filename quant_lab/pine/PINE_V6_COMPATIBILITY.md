# Pine v6 support in TradeLab Quant Lab

Generic diagnostic Python runtime, with no Flutter chart integration or
live execution. [Stage 4 evidence and limitations](PINE_STAGE4_EVIDENCE.md)
supersede the older first-failure diagnostics.

| Surface | Working subset | Acceptance limit |
| --- | --- | --- |
| Language / state | Block functions and overloads, per-context variables and lexical shadowing, function-local and conditional confirmed history, copy-safe alias graphs | Full qualifier/language parity, field-level varip and reference history are not implemented; loop lexical sites use their last closing evaluation. |
| TA | Existing kernels plus TR, Supertrend, MACD; bounded dynamic extrema and independent call paths; fixed-window native SMA/counters checked | Not full dynamic-length, gap, tie or intrabar native parity. AHV10 requires DMI and further strategy work. |
| Alerts | Local receipts only: dynamic alert messages, all / once per bar / once at close, and observations for global alertcondition | Historical and Replay do not deliver alerts; receipts simulate no external subscription, placeholders, or notification privileges. |
| MTF | Fixed UTC requested child contexts for scalar and tuple expressions, remote TA and user functions, explicit BTC/ETH archives, lower_tf arrays, gated historical lookahead, local Heikin-Ashi from explicit complete feed prefix | Realtime request merge, nested calls, missing-bar vendor equivalence beyond probes, calendar weeks/months, exchange session resampling and native HA initialization not established. |
| Time/symbol | Fixed aligned time/time_close, UTC chart-resolution sessions, caller-provided symbol type/mintick/pointvalue/IANA zone | No guessed market metadata or session/timezone alignment; IANA is supported for formatting, not session merge. |
| Drawings | Stateful line/box/label, chart points, tables, capped traces/GC/rollback, plot-style and marker/color receipts | No Flutter rendering, fill, or native drawing-history parity proof. |
| Strategy | Separate historical market-order broker emulator: single entry, reversals, next-open or on-close fills, percent commission and adverse tick slippage, close/cancel, P&L/read state | No external API, limit/stop/stop-limit, multi-order pyramiding, calc-on-fill, realtime ticks, bar magnifier or native fill parity. |

## Previous stage scope


Generic, bounded Python engine. No Flutter chart, trading, or existing AHV10
engine integration. See [model and AHV10 audit](PINE_MODEL_REQUIREMENTS.md)
and [previous native Replay evidence](REPLAY_REFERENCE_2025-12.md).

| Surface | Working subset | Boundaries |
| --- | --- | --- |
| Statements and scopes | Source positions, common parenthesized and continuation layouts, comma-separated assignments, nested if/else-if/else | Not the full grammar. Explicit size and step limits. Formal parameters may shadow; arbitrary local shadowing is not implemented. |
| Types and functions | Scalar/color and reference types, bounded const/input/simple/series checks, typed overload matching, named/default arguments, expression and block functions, typed methods, tuple return and destructuring, if/switch values | No full qualifier solver, native overload compatibility, recursion, or function-local histories. Function-local var/varip isolated by call path. |
| Series and TA | Confirmed scalar history, dynamic offsets, continuous global scalar expression/function-result history, scalar rollback and fixed-lookback TA | TA inside functions/irregular calls and dynamic TA lengths rejected. Native tie/gap/warm-up/precision not established for the full library. |
| Color and inputs | RGB/RGBA hex and named colors; new/rgb/getters; typed int/float/bool/string/color/symbol/timeframe/session/time inputs with constant options, validated overrides and explicit timestamp strings | Colors not rendered. Symbol/session/timeframe inputs are data, not subscriptions. No full native qualifier/type/option parity. |
| Text | String conversion and fixed numeric templates, simple indexed formatting, split arrays, replace/trim/search/substrings | No arbitrary locale/quoting/date formatting or complete template parity. |
| Collections and references | Scalar and UDT arrays, typed maps and fixed-shape matrices; reference aliases and shallow copies; var object and supported collection rollback; bounded array/map/matrix for-in | No direct collection nesting (use UDT fields), matrix resize, enum/color map keys, field-level varip or varip object arrays. |
| Requested series | Explicit closed UTC feeds by symbol and duration; fixed nested frame alignment; named OHLCV/time/index and literal offsets; tuple security and lower_tf arrays; timeframe/symbol metadata subset | No arbitrary expressions executed in the requested context, session/calendar resampling, live merge, provider backfill, or full sparse-feed parity. Unoffset HTF lookahead is denied by default and requires explicit diagnostic opt-in. |
| Drawings | Headless line/box/label, coordinate modes, getters/setters, bounded trace and GC, snapshot rollback | No chart renderer, chart.point overload, table/plotshape/plotchar, or native drawing parity. |
| Strategy and alerts | Numeric plots and simple local log output | Strategy/broker simulator and alert delivery not implemented in this runtime. |

## Evidence gates

1. **Native TradingView:** the generic historical probe compiled, and eight
   Pine Logs rows matched all 48 locally evaluated scalar/counter/array
   values including the initial missing prior value. The
   [source](conformance/pine_conformance_native.pine) is unchanged. Raw
   receipts are private. This is not native Replay/realtime or model parity.
2. **Real archived inputs, independent local check:** 4,608 BTCUSDT 5m bars
   and 384 hourly each for BTCUSDT/ETHUSDT; 384 expected hourly gaps-on
   updates, 4,596 rows with available lagged hourly value, 288 unchanged
   results after future input was clipped, and zero OHLC disagreements
   across 384 BTC hours. Native requested-expression parity is separate.
3. **Source diagnostics:** Forever fails at line 315 (function-local
   ta.pivothigh); Fractal fails at line 419 (unsupported alert).
   Event comparison on 576 bars, causal diagnosis of the 14 earlier
   differences, and AHV10 source/strategy parity were not reached.
4. Focused tests: python -m unittest discover -s quant_lab -p 'test_pine*.py'.
   Synthetic baseline: python quant_lab/benchmark_pine_runtime.py.
   Its memory probe traces Python heap, not Android or process-wide memory.

Potential Flutter architectures: an offline Dart port, isolated Python
embedding, or a versioned service. None is approved or adopted.
