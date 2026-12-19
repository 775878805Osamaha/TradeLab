# Pine v6 / Quant Lab — Stage 11 scoped evidence

Headless research on the existing draft branch. No original Pine file, private
reference, production chart, approved provider policy or margin configuration
was changed. No cloud service, app release, real-order route, APK, or held-out
market data was used. All TradingView prices, native logs and workbooks are
kept outside Git; this note exposes facts and code, not the raw evidence.

## Fresh native Replay probe

[Probe](../ict_replay_identity_probe.pine) SHA-256
`0aa73377119a6afc2d49aa81028966cded177a84160628f6fcc3ec2ee7c3fc86`.
Selected 2025-11-26 13:55 UTC; instrumented the half-open 14:00–14:40
window on 5m Binance spot charts. Both native chart origins were
2025-10-20 00:00 UTC. This was TradingView's actual Bar Replay, not a
historical reload or genuine realtime. The third run used TradingView's
[official synchronized All charts mode](https://www.tradingview.com/support/solutions/43000474024-how-do-i-turn-bar-replay-on/)
with separate visible ETH and BTC panes showing Replay. Replay can evaluate
more than once per update; counts below are raw paired log records, not
distinct ticks. Chart identity comparisons use only a boolean for equality to
`ticker.standard` and never print a replay-server/session identifier.

| Chart / request | Replay updates | Distinct confirmed 5m bars | Exact own 5m close (each of empty, qualified ID, standardized ID) | Missing peer 5m close | Peer HTF both values missing (each of four styles) |
|---|---:|---:|---:|---:|---:|
| BTC → ETH, Single chart | 42 | 8 | 42 | 42 | 42 |
| ETH → BTC, Single chart | 38 | 7 | 38 | 38 | 38 |
| BTC → ETH, All charts | 46 | 8 | 46 | 46 | 46 |

All 126 own HTF pairs were present. Dynamic routes selected the alternating
own/peer result in all 126 records. Both self and peer 1m arrays were empty in
these captures, so the array result does **not** distinguish symbols or prove
a lower-timeframe rule. The 126 peer requests returned 126 missing same-frame
closes and 504 missing HTF pairs (four pair variants per record), including
the offset confirmed expression. Do not generalize this to non-Replay,
other chart origins, or all identifier/market configurations. TradingView
[documents identifier and nested/dynamic request semantics](https://www.tradingview.com/pine-script-docs/concepts/other-timeframes-and-data/);
these records verify the narrower behavior above. Parser:
[identity receipt](../ict_replay_identity_report.py). Exact export hashes remain
with the private packet.

### Forever causality and the separate native-repeat discrepancy

[Intervention harness](../ict_replay_feed_intervention.py) runs the unchanged
checked-in observer on the same BTC archive twice, toggling only the explicit
ETH 60m series to an empty series in the second run. This is a stronger
counterfactual than a correlation but assumes a uniform outage over the
loaded archive. It does not infer undocumented Pine fields, trigger a
production fallback, use a script-specific event filter, or switch off
historical lookahead. **All 32 extras disappear (25 SMT, 6 order blocks, 1 sweep), no required event is removed, and all 157 events match in exact order across the 576 rows.** The uniform outage is sufficient to explain the archived event difference under this controlled local experiment, but does not prove every original native request or all future Replay modes. The historical 288/288 static reference remains valid
within its prior scope. The 14 native-to-native differences remain separate
from the 32 local extras. [Native observer builder/checker](../ict_forever_native_stage11.py)
uses the pinned model and only changes its input defaults to the observed
alignment/manual pair, then adds logging. Two Dec 2 UI runs at 16:55 UTC
produced byte-identical exports at actual origin Oct 27 00:00 UTC, including
six distinct confirmed Replay bars around 17:15. Both recorded bearish sweep
91374.31 at 17:15, with chart anchor Nov 30 20:45. The 27 warm-up samples
on Nov 26 and 3 historical warm-up samples on Dec 1 in these Replay
instances all lacked ETH high/low; the three bull anchors at Dec 1 00:00
had missing peer levels/buckets and false found flags. The two exports
also agree on the 9 observed anchor rows. This does not determine why the
old two longer runs diverged at 14 bars, nor does the limited observer
prove the full internal swing-tier graph around Dec 2.

## Fractal — two new native asset/configuration comparisons

New 5m Binance BTC and ETH captures used Bearish bias, auto 60m HTF, Early
CISD enabled and three default wick projections. On December 1 00:00–08:00
UTC, the native and local comparator matched both channels on all **96 bars
per asset**, with **2/2 BTC and 17/17 ETH events**, exact times, anchors,
decimal values and receipt ordering. Native first-loaded date was Oct 27;
the archived local price series begins Nov 17 (the ETH archive has OHLC
only and the model does not use volume). Thus this is scoped event parity
under the tested different warm-ups, not full same-origin, native realtime,
or graphic-object parity. Native capture error counters were zero. See
[the reproducible comparator](../ict_fractal_stage11.py); volumes and raw
market observations stay out of Git.

## AHV10 — two independent acceptance scopes

[Private gate and pinned receipt protocol](../ahv10_stage11.md). Original
11,298-bar scope still verifies 234 closes, 453 ordered local fills and
2,673 independent observer values on the original 297 monitored bars. The
separate extension verifies 11,481 / 5,990 / 11,481 candles, 87 Inputs,
238 TradingView closes, 461 local fills and the unchanged original prefix.
The 238 realized-equity points match official cumulative P&L within half a
cent. A direct comparison with the official workbook passes 21 displayed
fields across total/long/short, including the published expectation per
trade. Closed-leg drawdown 1779.21230 → 1779.21 and scoped intrabar
drawdown 1835.99630 → 1836.00 match at display precision under separate
definitions; the candle-close marked metric 1829.00230 is **not** either of
these. An append-only, source-pinned native observer and fail-closed
chunk comparison exist. Native full marked-equity and full bar-state
capture were not obtained in this batch; order mutations are not inferred.

## Independent engineering tracks

- [NautilusTrader](../NAUTILUS_LIQUIDITY_STAGE11.md): 15 actual offline
  cases isolate trade-bar quarter-volume injection from the L1 remainder
  path. GTC uses one adverse tick for residual; IOC cancels the residual;
  real posted L2 levels in the synthetic fixture lead to their own prices.
  The earlier two-vs-four difference is explained without changing Pine.
- [vn.py](../OFFLINE_VNPY_STAGE11.md) and [Jesse](../OFFLINE_JESSE_STAGE11.md)
  ran 12 and eight offline native cases under network-denied seccomp, with common
  comparators and explicit nonmatching execution models. No production
  dependency adopted. [Backtesting.py](../OFFLINE_ENGINE_COMPARISON_STAGE10.md)
  remains 10/10 in its previous limited scope. Full LEAN was not run;
  pinned launcher dependency restore could not reach NuGet. Hummingbot
  core ran [11 expected field checks](../OFFLINE_HUMMINGBOT_STAGE11.md) in an isolated compiled OrderBook probe; a full bot was not run. FinGPT inference remains blocked on rights/access to its manually gated base model.
- [Awesome Claude Trading](../OFFLINE_RESEARCH_EXAMPLES_STAGE11.md): all 13 pinned examples executed, 25 synthetic runs, with stable repeat receipts and changed cost sensitivity. Not 44 validated papers or six accepted strategies.
- [Kronos](../forecast_stage11.md): re-audit of frozen genuine CPU outputs
  on synthetic inputs finds 41/72 paths invalid and 13/24 origin-context
  cells without one valid path. Strict validation, bounded lazy resampling
  and matched close-only baseline scoring quantify attrition and distribution
  drift. There is no validated full market-grid run, retrospective
  independence claim, or simulated execution on malformed candle paths.
- [Android](../runtime_probe/ANDROID_STAGE11.md): official NDK cross-link,
  libpython compatibility checks, and command-line smoke harness now reach an
  arm64 API 24 ELF build, 16 KiB alignment and exact C ABI exports. No Android
  device execution or APK. Three separate Linux Dart FFI/isolate runs matched five response frames and verified cancellation and recovery. Host/ELF measurements are not Android latency.

See the [Master Acceptance Matrix](MASTER_ACCEPTANCE_MATRIX.md) for current
partial or blocked gates. Production broker/MTF parity, broad Fractal
native/realtime replay, cTrader session and longer Binance stability, and
the full research-agent operational acceptance remain open.
