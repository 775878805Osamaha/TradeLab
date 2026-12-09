# Stage 6 evidence: observed sessions, price-grid probe and forecasts

Pinned starting head: 1fac76371ef2747eda5a3bcbea588027b85b350b, draft #761.
These changes are limited to Quant Lab. No Flutter, APK, data-source policy,
risk policy, final holdout, real-order path, or private input data changed.

## Gold and AHV10

The original TLSEC1 TradingView receipt (SHA-256
87238a9f361063cddc10b9274412418f817e69267f35b1fe21819180dbfa0c32)
recorded TVC:GOLD 60, America/New_York, and mintick 0.001 consistently
across 5,385 rows. Actual session edges include five 30-minute bars and one
45-minute bar. An observed-feed probe passed all 5,385 inputs and 26,925
time/tick checks including those six closes. The timestamp checks use the
same receipt as the observed input. In a separate calculation, all 21,540
locally calculated Heikin-Ashi OHLC values also matched the native
Heikin-Ashi fields to 1e-8. Neither check is strategy parity.

AHV10 source SHA-256
c56228d7c374848392823d0ab7be18fae31c64871b734f5cb576d75d06e504c7 is unchanged.
Full-length input setup now accepts the gold feed without padding or omitting
a row, but replay of the original remains blocked by the off-tick exit on
bar 32 (2026-01-05 07:00 UTC, line 443). Explicit 120-minute confirmation
still stops at the missing verified 120-minute OHLC feed. The TLSEC1 peer
archive has 5,379 unique silver rows but no independently recorded silver
close timestamps, nor does it provide full native 120-minute OHLC or AHV10
Properties/trades. The diagnostic used nominal silver durations and a
specified point value, not proven trade metadata.

After user-approved Google sign-in, an independent TradingView smoke on
standard TVC:GOLD 1D confirmed 0.001 mintick, minmove 1, pricescale 1000,
point value 1, regular session and America/New_York. Explicit rounding of
literal +0.0005 and -0.0005 returned +0.001 and -0.001 respectively.
The explicit function follows this signed half-tick evidence. A marketable
off-grid long limit was accepted and filled at the close on submission
with process_orders_on_close. This observation does not identify implicit
normalization of stop/target thresholds. The expanded [price-grid probe](conformance/stage6_order_grid.pine) and [context capture](conformance/stage6_gold_context.pine) are separate from AHV10. Use long/short runs for
each order type, 0.4/0.5/0.6 tick fractions, a same-tick control and explicit
rounding control. Vary slippage, commission and process-on-close one at
a time. Require the exact bar and a non-gap discriminating touch, with
Inputs, Properties, symbol metadata and complete logs.

## Engine changes and limits

Observed closed feeds opt in separately from fixed UTC feeds. Nominal
resolution never overwrites actual open/close. Resampling groups caller
declared session windows and rejects gaps inside them instead of creating
candles. It does not guess an exchange calendar or automatically install
resampled 120-minute data. Chart-resolution time/time_close preserve real
edges on observed charts. Nested/realtime requests and general calendar
or nonaligned TradingView merge semantics are not certified.

Added alias-preserving, memoized UDT cloning and tests for cycles, shared
references, shallow copy, draft rollback, failure and commit. The isolated
snapshot stress benchmark reported 16.647 → 5.979 ms median across five
paired sequential runs (p95 52.595 → 26.501 ms); peak process RSS increased
by around 3 MiB. This is a synthetic snapshot microbenchmark, not a proven
end-to-end guarantee or transactional mutation journal. The archived
Forever candidate processed 4,608 bars in 241.027 s versus 304.400 s in
the prior stage, with the exact same serialized trace (SHA-256
10f546fa76176412556e99209dce5cbef7a18cdc66823bfc95e79638d9baf82c).
Runs are not paired in identical process conditions; the ~21% wall-time
difference is descriptive, not a controlled speedup claim. The existing
Fractal 63-event and 105-event references also reproduced without
differences; they are one archived window, not independent coverage.

Optional bounded historical request receipts carry symbol/timeframe,
call site, gap/lookahead flags, offset, returned component, last confirmed
raw bar and active-window timestamps. Archived final values do not
reconstruct developing intra-hour OHLC. These diagnostics do not suppress
SMT, order-block or sweep events, and do not determine the cause of the
32 Forever differences or the separate 14 native run differences. No new
independent Fractal native windows are claimed.

## Forecast research

Empirical CRPS was checked against the pairwise definition in seeded cases.
Added causal regime labels, baselines, MAE/RMSE, Brier and interval coverage.
The 22 × 25 grid diagnostic actually ran on fixed synthetic opportunities,
with common sizing, costs and fills for baseline, candidate, persistence
and statistical variants. It produced equity/drawdown and decision logs
and checked gains missed and losses avoided. The candidate was synthetic:
no new Kronos inference, independent validation, P&L surface or holdout.
No new integration of the separate Quant Lab frameworks was certified.

Official references:
[Sessions](https://www.tradingview.com/pine-script-docs/concepts/sessions/),
[Symbol metadata](https://www.tradingview.com/pine-script-docs/concepts/chart-information/),
[Explicit tick rounding](https://www.tradingview.com/pine-script-reference/v6/#fun_math.round_to_mintick),
[Broker Emulator](https://www.tradingview.com/pine-script-docs/concepts/strategies/#broker-emulator).

Local Python suite: 396 cases, 368 passed and 28 optional skips.

## Native reference extension and scoped stop emulator

Fresh TradingView captures from the January 1–20 overlap contain 297
TVC:GOLD 60m bars, 155 native requested GOLD 120m bars and 297 direct
OANDA:XAGUSD 60m bars. All 2,079 requested gold fields (including missing
values) and 594 independently referenced silver high/low fields matched.
Aggregation of the complete raw 60m gold buckets also matched all 155
native 120m OHLCV bars, including 12 one-hour and one 30-minute bucket.
Private original Pine Logs and SHA-256 are delivered outside source control.

In an independent native 60m script, the exact first AHV10 inputs were
accepted and the long protective stop filled at 4400.282, not at the raw
fractional argument. The discriminating 4419.0246 sell stop did not fire
on the 4419.025 low touch, then filled at 4419.024 at the later non-gap
crossing. The aligned 4419.025 and off-grid 4419.0254 both triggered at
the 4419.025 touch. This rules out nearest-tick treatment for the below-
tick input. On positive and on-grid chart quotes, floor-to-grid is
equivalent to a raw sell-stop threshold for touch detection, and it
reproduces the observed fill price.

The mirror short test observed 4465.1304 not firing on an exact
4465.130 high, then filling at 4465.131. A raw 4465.1296 buy stop filled
at the first touch, 4465.130. These cases justify a floor/ceil protective
stop profile on positive, on-grid OHLC only. The opt-in profile preserves
the request and applies to non-marketable protective stops under the
tested on-close, zero-slippage, zero-commission configuration. The strict
default and behavior of off-grid target/limit, negative price, immediate
marketable stop, and realtime orders are not changed or inferred.

A separate runtime type failure after bar 253 was caused by returning an
integer fallback from nz when an absent typed float map value required a
float. The general runtime now keeps that missing value's known type.
With both fixes, the unchanged AHV10 source and native GOLD 60/120 and
XAGUSD 60 overlap completed all 297 bars. The local diagnostic counted
five closed trades and one open unit. No complete native AHV10 List of
Trades/Properties tape was acquired to certify fills, sizing, equity
or full-year parity.

A sequential core-pinned single Forever pair measured 288.047 s legacy
and 242.849 s optimized, with the same exact serialized event hash.
This is complementary to the synthetic repeated snapshot benchmark.
