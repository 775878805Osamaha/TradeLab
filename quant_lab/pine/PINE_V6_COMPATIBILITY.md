# TradeLab Quant Lab Pine v6 compatibility

The research runtime is generic and does not alter the Flutter chart, the
existing AHV10 path, order execution, or the risk policy. The Dart chart's
typed study selector is not a Pine source compiler.

| Feature | Status | Scope and acceptance boundary |
| --- | --- | --- |
| Lexer, AST, multiline and indentation | Partial | Parenthesized/bracketed continuations, four-space or tab nesting, source spans, version and size limits. Unparenthesized wraps and hex-color tokens not yet supported. |
| Binding, types and qualifiers | Partial | Global and block-local bindings, reassignment, scalar and first-class reference types, lexical checks, inferred simple scalars, typed constants. No general qualifier inference, local persistence, or name shadowing. |
| Historical references | Partial | Literal and dynamic integer offsets 0–5,000 on named global series. No arbitrary-expression, block-local, or reference-value history. |
| Control flow | Partial | Nested if/else statements, counted for incl. dynamic upper bound, while, for-in over arrays incl. indexed pairs, break/continue. No expression-valued blocks, switch, or resizing during for-in. |
| Functions, overloads and named arguments | Partial | Allowlisted built-ins and basic overloads; named fields/options for supported constructors. No user-defined functions, tuple returns, or user-defined methods. |
| Arrays | Partial | Bounded scalar and UDT arrays, generic/legacy constructors, namespace/method dispatch, copy and aliasing, reverse/search/fill/join. Nested storage through UDT fields; direct arrays-of-arrays rejected per Pine type restrictions. |
| UDT and object state | Partial | Typed fields, default literals/constant expressions, named and positional construction, field mutations, shared IDs, shallow copy, transactional rollback for var-held object graphs. No field-level varip or varip object arrays; mixed references across persistence banks explicitly rejected. |
| Maps and matrices | Unsupported | Rejected; no dummy values. |
| Historical / Replay / realtime | Partial | Explicit OHLCV inputs, confirmed histories, provisional realtime updates, copy-on-step, var/varip scalar and supported array behavior. Local replay is not TradingView Replay and does not reproduce its feed or pick-point semantics. |
| Barstate | Partial | isfirst, isnew, isconfirmed, ishistory, isrealtime. Other flags unsupported. |
| ta.* | Partial | SMA, EMA, RMA, ATR, RSI, extrema and extrema offsets, pivots, change and crosses. Fixed bounded parameters, global calls evaluated each update. Local/conditional execution, vendor tie/gap parity and dynamic lengths not verified. |
| MTF, multi-symbol, sessions, request APIs, lookahead, gaps | Unsupported | No fetch or time-alignment semantics are emulated. |
| Drawings and outputs | Partial / unsupported | Numeric plot and one-string log output. Lines, boxes, labels, tables, plotshape, plotchar, coordinates, deletion and rendering/GC not implemented. |
| Strategy functions | Unsupported | No order, fill, broker or simulator hooks. |

The two pinned captures are **not executable**. The current first lexical
rejections are Fractal line 84, hex color in input syntax, and Forever line
109, hex color in input syntax. Removing these rejections alone would not
establish that the remainder of either program is supported. AHV10 source
runtime parity remains unverified; no established AHV10 implementation or
fixtures changed.

## Evidence

- [Independent conformance probes](conformance/pine_conformance_readme.md):
  the generic base probe matched six analytical outputs locally on 4,608
  private BTCUSDT candles in historical and Replay modes; five controlled
  realtime invocations exercised open/update/commit/next-bar behavior.
  TradingView Pine Editor opened, but Add to chart required login. No fresh
  native logs, compile result or native parity are claimed.
- [Prior Forever divergence evidence](REPLAY_REFERENCE_2025-12.md) remains
  unchanged. No fresh paired native replay and no root-cause conclusion.
- Run focused tests with
  `PYTHONDONTWRITEBYTECODE=1 python -m unittest discover -s quant_lab -p 'test_pine*.py'`.
- Run the synthetic UDT+array+EMA benchmark with
  `python quant_lab/benchmark_pine_runtime.py`. It measures compiler/step
  time, Replay, realtime update and tracemalloc Python heap separately.
  It does not measure MTF, native drawing, Android, or strategy performance.

## Flutter integration decision

Keep this reference implementation isolated until a validated operation set
and performance budget exist. A research HTTP service can expose versioned,
bounded JSON output streams, but incurs hosting, auth, network latency,
offline loss and review of who can access symbols and script inputs. A
Python Android embedding can work offline but adds ABI packaging, memory,
lifecycle and native dependency maintenance. A Dart port consumes no Python
runtime on-device but requires the same cross-runtime fixtures and duplicates
implementation effort. Do not substitute any candidate for the public chart
or AHV10 before native event-by-event tests, Android device benchmarks and
a release decision. No paid service or mobile code change is included.

References: [Pine execution model](https://www.tradingview.com/pine-script-docs/language/execution-model/),
[Pine type system](https://www.tradingview.com/pine-script-docs/language/type-system/),
[v6 migration](https://www.tradingview.com/pine-script-docs/migration-guides/to-pine-version-6/).
