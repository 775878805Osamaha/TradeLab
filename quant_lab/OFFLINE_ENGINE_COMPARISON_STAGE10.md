# Stage 10: independent external-engine execution controls

These are diagnostic controls, not profitable-strategy tests or paper/live
deployment. No optional wheel was added to application requirements or default
CI. Third-party engines were run in a separate installed-wheel directory and in
a fresh Linux user/network namespace. The isolated suite used Python 3.12,
pandas 3.1.2 and NumPy 2.5.5.

## Data and comparisons

The source was the first 48 contiguous hourly candles (2025-01-01 00:00
through 2025-01-02 23:00 UTC by opening time) of the official
[Binance Spot archive](https://data.binance.vision/data/spot/monthly/klines/BTCUSDT/1h/BTCUSDT-1h-2025-01.zip).
The official checksum matched the archive and the independent program pin:
`e7f2aaa5396a8062a57ab29ce9fab2d76b2c84ec58815d4ab7b3fe16f78c7118`.
No market dataset is checked in. The test range is an existing public research
period, not a reserved holdout. The schedules are fixed by bar index, not
dependent on prices; the cash allocation and 0.10% fees are diagnostic
controls, not venue settings or the production risk policy. Comparisons use
exact execution bars, side, quantity and price; P&L and commission allow
1e-8 absolute only for float representation.

- **[Backtesting.py 0.6.6](https://pypi.org/project/backtesting/0.6.6/):**
  10 paired closed-position controls agreed, six synthetic (both directions
  at next-open, on-close and adverse stop-gap) and four on public data
  (both directions at next-open/on-close). On the synthetic gaps, the
  long sells at 90, below its stop threshold 95, and the short covers at
  110, above its stop threshold 105. A supported tool for bounded OHLC
  cross-checks; neither fill depth nor general TradingView order parity is
  certified. Short controls use the same explicitly simulated historical
  semantics, not cash-spot short orders.
- **[NautilusTrader 1.231.0](https://pypi.org/project/nautilus-trader/1.231.0/):**
  the separate public-data cash-spot long on-close test matched entry and
  exit bars, prices 93607.74 / 97212.68, one unit per fill, fees 93.60774 /
  97.21268 USDT, and net arithmetic. Closed OHLCV was timestamped at the
  exclusive hourly endpoint for the Nautilus feed, distinct from the venue
  CSV's opening labels. This is a comparison on bar execution rather than
  recovered historic quote/depth chronology. The earlier synthetic depth,
  slippage and stop suite was independently re-executed unchanged.
- A **new non-equivalence boundary** is preserved, not normalized away.
  With synthetic volume of exactly 1 and a 1-unit market order,
  Nautilus reported 4 executions vs Pine's 2: 0.25 at 100 and 0.75 at
  100.01 on the buy; 0.25 at 100 and 0.75 at 99.99 on the sell. The fee
  and prices are from the native Nautilus fill objects. This measures a
  property of the engine's bar simulation on this synthetic input, not
  historical Binance liquidity or actual slippage. The same control with
  ample volume matched. It is a reason to keep full per-order fill records
  and not adopt simple bar fills for depth-sensitive comparisons.

Four focused tests passed with both optional wheels. Default environments
without the extras run the two local controls and explicitly skip the two
optional external tests. Three fresh-process runs per engine produced
identical canonical data digests. Wall median/range, including interpreter
and imports, and sampled peak RSS:

| Probe | Wall median | Wall range | Peak RSS range |
| --- | ---: | ---: | ---: |
| Backtesting.py 10 paired cells | 1.026 s | 0.948–1.215 s | 135,364–136,876 KiB |
| Nautilus two cells (one divergence) | 0.816 s | 0.715–0.819 s | 351,344–351,968 KiB |

These are different workloads, not an engine-speed ranking or Android result.

## Reproduction, dependencies and blockers

Provide separately audited wheels for `backtesting==0.6.6` and
`nautilus_trader==1.231.0`; use a network-isolated process. No exchange API,
keys or credentials are used.

    unshare -Urn python quant_lab/offline_engine_comparison.py --archive "$ZIP" --checksum "$SIDE_CAR"
    unshare -Urn python quant_lab/offline_nautilus_ohlc.py "$ZIP" "$SIDE_CAR" --include-synthetic-boundary
    unshare -Urn python -m unittest discover -s quant_lab -p test_offline_engine_comparison.py -v

The wheel license files say AGPL v3 for Backtesting.py and LGPL v3 for
NautilusTrader. This execution audit does not decide production distribution
obligations and does not vendor upstream code. Full LEAN wasn't available
(no installed .NET runtime or built LEAN launcher on the host); the previous
exact stop-method harness does not count as a full LEAN run. Jesse,
Hummingbot, vn.py and FinGPT were not available in the isolated interpreter
and were not installed or certified in this batch. Do not bundle extra
engines until a separate pinned offline environment and a comparable gap,
fill or modeling benchmark justify them.
