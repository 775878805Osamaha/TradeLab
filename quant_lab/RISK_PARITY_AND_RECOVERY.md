# Quant Lab: loss-halt parity, gated evaluation and public data recovery

Baseline: `f866bf132bdca4febce6fb77381f4aacdeef3e79`, already verified in
[draft pull request #761](https://github.com/775878805Osamaha/TradeLab/pull/761).
No chart, APK, production brokerage, real trading, or risk-policy changes.

## VectorBT: previously missing 4% UTC halt branch

The historical VectorBT planner now independently follows the existing daily
loss fraction, retaining pending liquidation across UTC midnight and denying
same-open re-entry. Events, size, price, fees and equity are compared with
TradeLab's reference. Seven isolated tests passed. Four controlled synthetic
scenarios exercised five halts, including a close-trigger carried overnight,
an opening gap and terminal suppression.

Official Binance March 2020 BTC and ETH Spot 1h archives passed SHA-256 check
and each had one missing hour, 2020-03-04 10:00 UTC. No gap was filled. Over
the longest contiguous slice in each archive, only the first 396 training
candles (March 4 11:00 through March 20 23:00 UTC, exclusive) were replayed:
896/896 comparisons for each market matched. On ETH all **20 loss halts**
matched, together with 24,648 orders and 354,816 equity marks; BTC matched
23,752 orders and no halts. Warm scoped runs were 2.00 s ETH, 1.68 s BTC,
excluding imports. Purposefully stressful diagnostic windows are not
performance validation or holdout evidence.

## Freqtrade: distinguish native support from observed behavior

`freqtrade_order_audit.py` compares independently captured placement, fill,
timeout, price, quantity and reason, and refuses to imply execution parity
when semantics differ. In a network-blocked Freqtrade 2026.11 backtest on 595
real BTCUSDT Spot 1h candles, a limit stayed pending from 02:00 to 04:00 UTC
Jan 1 2025 before filling (price, quantity and time matched the scoped
reference); a second limit timed out without filling (exact cancellation
time not certified), and a
stop executed at 93046.56 at 09:00 UTC. A requested 5 USDT stake was raised
to the guarded minimum and filled (~5.52 USDT after precision); a requested
3 USDT stake did not fill. The limits metadata is a pinned diagnostic
snapshot, not point-in-time exchange-rule history. A separate controlled
engine probe exposed a gap ambiguity: for a 95 stop and open 91, the engine
used 91 with high 93, but 95 with high 98. That differs from assuming fills
at the open for all gaps. OHLC-only native Freqtrade is not a model of
nonzero market slippage or volume-constrained partial fills; position
adjustment and custom order price are not substitutes. No broad TradeLab
paper-engine, live-execution or policy match is claimed.
[Freqtrade assumptions](https://www.freqtrade.io/en/stable/backtesting/#assumptions-made-by-backtesting).

## Binance connectivity and operator actions

Phase diagnostics identified variable connect/TLS latency exceeding the
original short bounds on the managed route. At increased opt-in timeout,
the public REST endpoint returned HTTP 200 in 8.17 s and the WebSocket
upgraded in 7.23 s. A full BTCUSDT Spot probe synchronized a REST snapshot
with live depth, deliberately closed the socket, refused the old quote and
verified synchronization on a new generation. Another bounded attempt
timed out during WebSocket handshake, while independent REST worked.
Observed success is not a stable availability claim or proof of the
upstream cause between proxy and provider. No access policy changed; no
keys, alternate venue, or private orders. The default CCXT and Cryptofeed
transport behavior is unchanged.

- [cTrader read-only recovery and broker evidence](CTRADER_READ_ONLY.md):
  /healthz reached HTTP 200; anonymous session received 401; no verified
  broker session or instrument data. Seven local tests passed.
- [TradingView export checklist in Arabic](ICT_EXPORT_GUIDE_AR.md):
  exact two source scripts, date/timeframe and input files. The log parser
  and comparator are tested; no original exports or logging bindings are
  available and no Pine equivalence is claimed.
- [Independent family evaluator](FAMILY_JUDGE.md): owner pins and recomputes
  development before either holdout file is opened. Shares the existing
  anti-reuse ledger; no strategy approval. Three tests include zero-survivor
  rejection, permission checks and overlap refusal. An audited January
  2021 Binance BTC development run verified zero survivors and neither
  holdout file opened. The three restricted desk roles now audit the
  boundary without enabling final data, risk approval or orders.

The forthcoming third-party engines prompt was not yet received. No extra
trading dependencies or real execution routes were added here.

## Longer-history ingestion

The audited loader now accepts a continuous range crossing Binance's timestamp
unit transition: native milliseconds before 2025, native microseconds from
2025; the output preserves exclusive close boundaries without filling gaps.
A five-year period can be requested, but is not a five-year study result.

- Actual January 2021 BTC/ETH/SOL 1h: 2,232 source, 1,785 development bars;
  2,688 evaluations, zero validation survivors.
- Actual consecutive December 2024–January 2025 BTCUSDT 1h: 1,488 source,
  1,190 development bars; 896 evaluations, zero validation survivors.
- Actual May–July 2021 BTC/ETH/SOL 1h and 4h: 18 archives, 8,280
  source and 6,621 development bars, 5,376 evaluations, zero validation
  survivors. Legacy loop measured 0.92–1.20 s on 1h and 0.22–0.25 s on 4h.
- In total: 12,000 source bars, 9,596 development bars and 8,960
  evaluations across the three non-overlapping sets above.
- February 2021 BTCUSDT 1h was rejected before research: the official candle
  at 2021-02-11 03:00 UTC has a close timestamp at 03:40:54.773 (zero trades),
  not the expected hourly close. Archive SHA-256
  `8cd20f5058dc7585cfa874a3ab0e5fd0096f369c182d8fda80dc16495050e018`.
  No silent repair or substitution. These are distinct research windows,
  not a claim of maximum available continuous coverage.

The local desk rerun on audited January 2021 research artifacts
(BTC and ETH hourly) completed ten active development tasks plus three
read-only boundary attestations (7.36 s in one run); the final evaluator,
risk approval and order routes were not activated. QuantStats verified the
diagnostic report.
