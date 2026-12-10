# Stage 13: isolated historical limit-price verification

TradingView documents that nonzero
[`backtest_fill_limits_assumption`](https://www.tradingview.com/pine-script-docs/concepts/strategies/#slippage-and-unfilled-limits)
requires the market to move the specified number of ticks past a limit, but
reports a verified execution at the original limit. The
[Properties documentation](https://www.tradingview.com/support/solutions/43000628599-strategy-properties/)
describes the same intrabar threshold plus the effective Properties control.

The compiler accepts a bounded nonnegative integer in the named
`strategy()` argument. Nonzero requires an explicit `syminfo.mintick`
metadata value at runtime. It enables only this supported subset:

- One initially passive, aligned-price limit entry while flat, fixed quantity,
  no margin or equity sizing, next-bar historical execution.
- A long limit uses `limit - N × tick`; a short uses `limit + N × tick`.
  Exactly passing the threshold fills at the requested limit, not the more
  favorable verification print. A mere touch stays pending with the original
  submitted bar and order ID. Existing stop/market slippage is unchanged.
- An already-eligible open, stop-limit verification, bracket limit
  verification, and verification with on-close placement are rejected
  explicitly rather than extrapolated from an intrabar rule. The original
  zero-tick Pine path and closed bar behavior are unchanged.

There is no order routing, no change to AHV10 policies and no assumption
that native Pine's simulated fills model real exchange liquidity.

## Independent A/B receipt

`pine_limit_verification_stage13_probe.py` prepares standalone paired
TradingView scripts (0 and 1 verify tick) without modifying the existing
Stage 12 probe or embedding the private archive. It needs predeclared
`side`, `start_ms`, `limit_distance` in ticks and the derived `limit`
preserved as a decimal string in a private JSON case file. Test on standard
TVC:GOLD 60-minute candles, one order per run. Use distinct fresh scripts so
a previously saved strategy Properties override does not accidentally
replace the declaration. Record the effective verify ticks, tick size,
point value, commission, quantity, slippage and dataset origin before
downloading raw Pine Logs. The trace's treatment tag proves only what the
source declared, not the current UI's Properties.

`archived_gold_window()` checks the original Stage 10 chart capture
SHA-256 and confirms exactly three independent contiguous chart candles.
The first establishes the requested limit from the chosen tick distance,
the second touches it without penetration, and the third crosses the
threshold without an opening gap through it. `compare_gold()` verifies the
native Pine Logs SHA (if supplied), declared treatment marker, complete
three-bar observation window, independently provided chart OHLC and
resulting position states. Native metrics checked are first fill candle
interval, fill price, signed quantity and commission. No intrabar timestamp
is inferred from OHLC. Private logs and archived candle values do not belong
in Git.

## Native result

TradingView ran four independent native script variant runs on the planned
Gold windows. The verifier used the unmodified exported `Date,Message`
files and explicit `compact-v1` treatment tags from the separately generated
capture sources. All 12 observed chart rows (three per case, repeated
across treatments) match the independent pinned chart archive. The four
observed entry candle intervals, requested limit execution prices, signed
quantities and commissions agree with the local broker. Both buy and sell
entries fill one hourly candle later with verification 1 than with 0,
without changing their execution price, size or fee. This does not certify
opening-gap handling, exact intrabar execution time or a broader broker
profile.

| Native capture | Raw SHA-256 |
| --- | --- |
| Buy, verification 0 | `91ccd81f1e907c49146616eb234a969a69ae5bfbe2f982a1a48031ac18e83ce1` |
| Buy, verification 1 | `d25509338dfd2cc404d086e03ed08fb5910446c0253ffacfbede331eeabc3f94` |
| Sell, verification 0 | `23cde3b68272d37d8f8cf79d512ee16a91ade61a09bc2edcbdafad17f30191cc` |
| Sell, verification 1 | `0dc3815a3ea54cfe14865654edc81421584a9c2f44663bd4d84fdfd537c252c5` |

The standalone tests exercise synthetic fixtures and integrity checks; the
market captures and chart archive remain private.

## Independent stop and stop-limit check (zero verification)

Four additional native captures run the separate Stage 12 probe with
verification disabled, one fixed-size order per run, zero margin, two
slippage ticks and 0.25% commission. All 52 case-and-candle observations
(13 per case, over a single trace window) match against the independently
archived Stage 6 Gold chart, SHA-256
`987f482245323dfa71f20f2d2a05e1b2727e019f4ddd7737c702317dfe5d7314`.
The comparator verifies the requested stop/limit, quantity, signed size,
first entry candle, execution price and commission. Local phase names
below describe the OHLC path model, not a native intrabar timestamp.

| Case | Local fill relative to submission | Native raw SHA-256 |
| --- | --- | --- |
| Buy stop | Bar 1, intrabar | `b4e9cf530140bfe2671fa81ebfeef2a92b50e69c215a4e53629633139e9de5b7` |
| Sell stop | Bar 1, gap open | `e46361a5f210b546cfb27cf8e56a8f3301c3fd6667f12a2af8642456eba41bd7` |
| Buy stop-limit | Bar 4, intrabar pullback | `485729ab93254a7cdc5c6b9676478db4e40c81b691d90fe81e97389444a96118` |
| Sell stop-limit | Bar 1, intrabar | `84bb29d766fb8c2048951a2f6698374f6fb18994698f6e3c424486b1e88c8a63` |

No order semantics changed to fit these additional logs. The evidence
does not generalize to nonzero verification with stop-limit orders or
to any cases still explicitly rejected by this profile.
