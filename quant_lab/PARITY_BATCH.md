# Quant Lab: second research and parity batch

Base commit: `d1be4870cdeb00bad413f27a00e764bce0c9aeef` (draft PR #761).
No APK, Flutter chart, AHV10 fixture, trade routing or risk policy changes.

## Execution comparison

- **Freqtrade 2026.11** ran an offline backtest (network calls disabled in its
  runner), using the prior 595 audited BTCUSDT Spot bars and a separately
  authored SMA(2,5) test strategy. New `freqtrade_parity.py` compares the two
  distinct executions under the same frozen diagnostic rules. All 140 fills
  across 70 trades matched: instant, price, lot-floored quantity, computed
  quote fee, exit reason and published net (tolerance 1e-8 for rounded net).
  Forced exit is last **open**, not last close; stake 1,000 USDT, initial
  balance 10,000 USDT, fee 15 bps per side, step 0.00001, no slippage, one
  long position. Independent export SHA-256:
  `6aa496f75d124c688a7912af144a1d00873670b106f161f6c9fad21a22b0c94e`.
  Candle input SHA-256:
  `0f5836f30164b475e79b972d3a0b2d1b1ac64af34544f26650abf8b209f98dac`.
  Unproven: nonzero slippage, binding balances or minimum notional, partial
  fills, stops, multiple assets, position sizing under the risk policy, and
  live/paper feed. The frozen profile does not alter the original engine or
  grant any approval. [Freqtrade backtesting assumptions](https://www.freqtrade.io/en/stable/backtesting/#assumptions-made-by-backtesting).
- **VectorBT 1.2.2** optional isolated profile: four real windows, 896 each
  (800 moving-average variants plus 96 across four additional hypotheses).
  All 3,584 configuration/window comparisons matched, with 303,184 modeled
  orders and 3,931,648 marked equity comparisons. The measured windows are
  prior audited BTCUSDT 1h and annual-study 4h training partitions on BTC,
  ETH, SOL; 446/1,314 training bars per window. 1.85 s (1h) and 4.06–4.34 s
  (4h), excluding imports, including comparator, single development host.
  The vector model still does not enforce daily loss halts; the event-driven
  reference flags those cases non-comparable. This is training parity only;
  no claim of matching TradingView, a strategy approval, or expected returns.

## Full-year study

`long_binance_research.py ARCHIVE_ROOT NEW_OUTPUT --annual-2025 --families`
verifies 72 independent exchange checksum sidecars and full archive integrity.
January–December 2025, BTCUSDT/ETHUSDT/SOLUSDT, 1h and 4h: 32,850 source bars,
26,280 development bars, 6,570 public remainder bars excluded from research.
There are five strategy families: SMA cross plus time-series momentum,
Donchian breakout, mean reversion and ATR range expansion. Results include
4,800 original-lane and 576 additional-lane training evaluations (not 5,376
distinct strategies), with **zero validation survivors**. The new families
are development-only; the sealed evaluator still accepts only its existing
candidate schema. No thresholds weakened. Public archive inspection is not a
confidential final holdout. It is not a proof of the maximum available
history outside these markets/frames. Measured development runs: legacy
1h 3.36–4.43 s, 4h 0.89–0.99 s; additional families 1h 1.19–1.74 s,
4h 0.37–0.48 s. [Official public data layout](https://github.com/binance/binance-public-data).

## Desk, market access and Pine evidence

- **10/13 roles executed** in a real-data development cycle (~5.65 s end to
  end on one host). Added four research families via a separate
  checksum-linked output and a skfolio diagnostic with explicitly pinned
  development-only inputs. BTCUSDT/ETHUSDT 4h fit on 1,314 and evaluated on
  the following 438 bars without refit. Optimized +0.249% vs +0.379%
  equal-weight, drawdown 1.269% vs 1.347%; simulated, no activation.
  QuantStats report verified. Final Judge, Risk Officer and Execution Trader
  all remain blocked as intended. No cloud service or model agent claimed.
- **Binance Spot**: official public REST and WebSocket timed out in this
  environment. New opt-in smoke covers independent REST liveness, first
  synchronized snapshot and a forced reconnect requiring a second valid
  sync. Three controlled tests passed (success, timeout and a sequence gap).
  The live check did not expose a quote and did not verify reconnection;
  the library-specific existing CCXT and Cryptofeed coverage is distinct.
- **cTrader**: public gateway configuration returned 200; unauthenticated
  session endpoint returned 401 `session_expired`. cTrader gateway 48/48
  offline protocol tests passed on the unchanged gateway sources, which is
  not a broker data feed or gold parity. No fresh app-linked, read-only
  session or verified broker history; no fallback provider. A site login
  alone does not furnish that TradeLab gateway scope.
- **CantoLab ICT/SMC**: added a comparator requiring reviewed exports of the
  exact pinned Pine scripts, comparing every candle for event, confirmation
  and anchor; 11 new tests. No real Pine export was available for either
  original model, so no Pine parity claimed. Independent research analogs
  cannot stand in for the original scripts. See [ICT reference](ICT_REFERENCE.md).
- No new production libraries; no additional trading-platform framework
  was selected without the forthcoming specifications.
