# Public Binance historical evidence and integration scope

Production data was not replaced or repaired. The source is Binance Spot.

## Read-only public dataset audit
- The prior 1m BTCUSDT/ETHUSDT manifest records 8,580,344 eligible rows (4,290,172 per symbol), SHA-256 `37857305735528e88680322da49b6ecf5fca60d982fd52aa5feb7647fdcd9c78`. This is not full history continuity or ingestion into Android.
- The separate **BTCUSDT 5m** daily/monthly comparison remains quarantined for eight monthly partitions. The reviewed receipt has SHA-256 `2dcbade8d97f73c227bd74696898e5bacdd306b3c57d038dd882791d63403294`. Do not mix this grid with the 1m manifest.
- On 2026-12-14 the public Binance Spot REST endpoint `https://data-api.binance.vision/api/v3/klines` returned HTTP 200 for all five missing 5m windows, with both immediate boundary opens present and zero opens inside. Query per window was BTCUSDT/5m, start one candle before the interval, end one candle after, limit 64. Three initial queries had transport errors, then returned HTTP 200 when retried. This is corroboration from the public API, not proof of why the provider lacks the rows, authorization to fill them, or resolution of the separately anomalous archive months.

| Inclusive UTC start ms | Exclusive UTC end ms | Expected 5m opens | REST observed inside |
|---:|---:|---:|---:|
| 1587780000000 | 1587789000000 | 30 | 0 |
| 1593309600000 | 1593322200000 | 42 | 0 |
| 1606716000000 | 1606719600000 | 12 | 0 |
| 1614996000000 | 1615001400000 | 18 | 0 |
| 1632898800000 | 1632906000000 | 24 | 0 |

Binance Spot archive metadata documents microsecond timestamps from 2025-01-01; these historical REST probes were milliseconds and used pre-2025 ranges. No mixed-unit normalization change was made. [Official archive documentation](https://github.com/binance/binance-public-data) and [official Spot REST documentation](https://developers.binance.com/en/docs/products/spot/rest-api/market-data-endpoints).

## Prior Linux result, not re-executed
Verified existing receipt SHA-256 `bec7597b2dc136ec1f02d7d2a17af807906aa75863651f99724f0aa11327b810`: 525,600 BTCUSDT 1m rows from official 2025 files, 420.765 s wall, 418.388 s CPU, RSS 19.5 MiB, public witness 124 closes and 249 fills. It is a baseline for the earlier Linux evaluator, not a measurement of this commit or Android. The separate sealed Android transport keeps its 100,000-row cap and rejects the full-year job. The cancellation change has a targeted partition-equivalence and cleanup regression, not a replacement benchmark.

## cTrader scope
New bounded owner-gated quote stream reconnects and retires old socket listeners, coalesces while a consumer is busy, and marks discontinuities as unverified instead of pretending to backfill. This is snapshot delivery, not lossless ticks or completed market history. Tested with synthetic peers and the existing transport implementation; live market/session restore and hosted durable database still unqualified. No public endpoints installed and no market writes enabled.

### Owner app pairing and broker catalog (source qualification only)

- Gated Flutter owner-data pairing runs only on the pinned origin with an OS-verified App Link. It copies the challenge, never the verifier. A copied owner invitation must match the outstanding challenge before opening; legacy ticket returns and legacy data paths are excluded in that mode. The verified app's single-use response binds one DEMO account and a server-defined expiry. A canceled app generation cannot repopulate the UI.
- The authenticated catalog has no caller-selectable account. It revalidates the durable binding after fetching data, returns only exact provider names and IDs, and rejects invalid, duplicate or oversized results. An independently authorized operator can atomically retire the indices for their own DEMO binding even when the app never receives the handoff. No public operator endpoint is defined.
- Local Node tests use an in-process Redis command double. Flutter tests use Linux with a synthetic verified-link provider and an HTTP mock. This is not real Redis, Vercel protection, Android App Links, DEMO broker-market, or TradingView evidence. Owner history is not wired to the Flutter chart in this mode; no fallback to the legacy gateway is permitted. The production route is not switched and the owner invitation must not be issued based on this receipt.

### Read-only chart history (follow-up; source and fixtures)

- Under explicit owner-data mode, the chart now loads one page of at most 128 closed bars using a short, symbol-scoped capability from the verified DEMO binding. Legacy routes receive neither the app credential nor the history ticket. The client checks alignment, closed bounds, chronology, OHLC, tick volume, reported gaps and continuation before returning a frame. Late pages from a locally retired session are discarded. Scroll back asks for an exclusive older cutoff; no missing candles are synthesized.
- Shared HTTP ports allow the pinned, finite ticket/history requests to be dispatched by a Vercel function without a persistent WebSocket. The router is disabled by default and does not own platform deployment, asset links or operator issuance. Unit fixtures cover independent admission around the broker call, revocation in flight, duplicate query fields, and output field minimization.
- This does not certify Production or Redis, deploy new Vercel routes, authorize DEMO, implement session-calendar aggregation, or make historical pages available for Deep Backtesting/Replay. No APK was built.

### Exact broker symbol discovery in the Android Preview picker

The opt-in paired owner's chart search includes all exact, validated names returned by that account's catalog. It doesn't list local cTrader defaults the broker didn't confirm, or guess which unresolved names represent metals, FX, energy or crypto. Unknown classifications are grouped under Broker markets. Known exact matches keep existing labels. Selection is fenced to the same account generation. Fixture tests covered broker-only discovery, no fabricated default, and broker suffix search; no real broker instruments are claimed available.
