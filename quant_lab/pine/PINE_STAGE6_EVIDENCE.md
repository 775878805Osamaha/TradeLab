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
time/tick checks including those six closes. Its expected *time* fields come
from the same native receipt; it is not independent strategy parity.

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

The explicit math.round_to_mintick function is supported (ties toward the
larger multiple). It does not normalize broker stop/target parameters.
The independent [TradingView probe](conformance/stage6_order_grid.pine)
separates signal, submitted price and actual fill. The exact chart was
opened but running the script required sign-in; no new native evidence
or accepted off-tick threshold has been verified. Use long/short runs for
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
end-to-end Forever speedup or transactional mutation journal.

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

Local Python suite: 389 cases, 361 passed and 28 optional skips.
