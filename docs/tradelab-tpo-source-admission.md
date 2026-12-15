# Time Price Opportunity: bounded source qualification and ETHUSDT pilot

TradeLab's candidate reducer marks a price row once per UTC time block when a
trade is **actually observed** in that row. Repeated fills do not add letters
and a jump between two reported prices does not fill intervening rows. The
public [TradingView TPO reference](https://www.tradingview.com/support/solutions/43000725590-time-price-opportunity-charts-explained/)
describes the letter/block convention. This is not a claim about TradingView
price-source calculations, market sessions, POC/value area or Android parity.

## Public witnessed engineering fixture

- Binance Vision Spot **ETHUSDT**, [dated aggregate-trade ZIP](https://data.binance.vision/data/spot/daily/aggTrades/ETHUSDT/ETHUSDT-aggTrades-2025-12-01.zip)
  and [vendor checksum](https://data.binance.vision/data/spot/daily/aggTrades/ETHUSDT/ETHUSDT-aggTrades-2025-12-01.zip.CHECKSUM).
- Archive SHA-256 `9b5f02f3376339a5bb4a2f0038b5cb31e42973740c8bebb70083fa74ef11b9ca`.
  ZIP: **28,599,113 bytes**. Its single CSV member declares **163,641,750 bytes**.
  Source timestamps are microseconds; the offline verifier checks microseconds
  before converting to millisecond interval boundaries. Upstream Spot aggregate
  trade grouping is documented in the [Binance market API](https://developers.binance.com/en/docs/catalog/core-trading-spot-trading/api/rest-api/market).
- Profile: **2025-12-01 10:00:00–11:00:00 UTC**, exclusive end, two full
  30-minute blocks. Left witness aggregate **1818733759**, **09:59:59.628 UTC**;
  right witness aggregate **1818767663**, **11:00:00.997 UTC**.
- **33,905 contiguous aggregate rows / 97,919 contiguous underlying trade IDs**,
  including witnesses, ID endpoints **3254507571–3254605489**. The observed
  prices are exact multiples of the chosen $0.01 base grid; a row uses ten
  such grid units ($0.10). This does not assert a historical exchange filter
  from the present exchange-info response.
- **166 occupied price-time cells** across the bounded **91-row** span
  **$2,837.50–$2,846.50** by row floor. A separate Python Decimal/set oracle
  and the typed Dart projection agree on each cell and first witness.
- Output profile fixture: **3,200,405 bytes**, SHA-256
  `551c9c1b4453d9cf7f558984f1eaafcd050eac960b8c4999257204646cc35831`.
  The offline extraction receipt measured **1.511 s**, **35,780 KiB peak RSS**
  on Linux, including checksum and fixture serialization. Neither the ZIP nor
  the generated trade fixture is included in version control.

## Reproduce the typed in-memory fixture

Download the official ZIP and matching checksum to a local test directory,
verify the checksum, then run this from the repository root:

```sh
python3 flutter_app/tool/verify_binance_tpo_archive.py \
  --archive /tmp/tpo/ETHUSDT-aggTrades-2025-12-01.zip \
  --checksum /tmp/tpo/ETHUSDT-aggTrades-2025-12-01.zip.CHECKSUM \
  --start 2025-12-01T10:00:00+00:00 --end 2025-12-01T11:00:00+00:00 \
  --block-minutes 30 --time-unit us --tick 0.01 --ticks-per-row 10 \
  --output /tmp/tpo/profile.json
cd flutter_app
TRADELAB_TPO_OFFICIAL_FIXTURE=/tmp/tpo flutter test --no-pub test/binance_trade_tpo_test.dart
```

The reducer independently rejects missing before/after witnesses, unstable
trade-ID continuity, out-of-order timestamps, unsupported or misaligned time
blocks, future windows, off-grid prices, and budget overflow. Bounds are
**1,000 aggregate records per page**, no more than **100,000 aggregate or
underlying trade IDs** in the candidate, **2–48 blocks**, **480 price rows**,
and **12,000 occupied cells**. An unoccupied or clipped profile is not silently
promoted. No Android archive or source cap was changed.

## Why general TPO and 30-minute online delivery stay disabled

- `Preview34ClosedCandles` and `Preview34PublicHistoryPane` accept closed
  **klines** and candle-window receipts. They cannot recover prints or legal
  price visits within a block. The 1,000-row on-demand Recent Trades snapshot
  used by Range/Renko/Footprint/Volume Candles is not proof of a complete
  standard TPO profile.
- The existing Binance kline archive reader caps compressed and inflated
  members at **16 MiB** and **32 MiB** respectively. The vendor aggregate-trade
  day used here exceeds **both** caps. The offline witness utility runs outside
  that mobile intake and does not change its limits. The owner-only signed
  History Archive is not a public trade-data import fallback.
- A broader on-demand provider must bind one approved public symbol and bounded
  UTC request, stream a verified subset into a distinct local typed data
  stream, preserve endpoint witnesses and cross-page raw/aggregate IDs, enforce
  cancellation/deadlines, and publish only after the exact coupled receipt.
  Candidate alternatives are bounded public `aggTrades` ID pagination or a
  small independently authenticated subset produced by an approved existing
  pipeline. The workflow below uses the bounded REST path only; it does not
  enable the full archive, general TPO, 30-minute streaming or Android parity.
  No APK, production settings or new hosting were needed.

## Bounded public REST candidate

`BinanceTpoRest` is the bounded Spot transport for the narrow ETHUSDT pilot:

- Only HTTPS GET to the fixed Binance public host, no credentials, redirects,
  provider fallback, retries, background sync or exposure through Preview.
- Fixes the admission cutoff before dispatch. It probes both anchors by
  bounded inclusive UTC queries: the left query ends one millisecond before the
  start; the right query asks for the earliest aggregate at or after the
  exclusive end. The lookbacks/lookaheads are 1/10/60 seconds and only widen
  on a valid empty response. Each anchor is checked against its actual UTC
  query bounds and the fixed admission cutoff.
- Preflights represented underlying IDs and the number of pages before fetching
  bulk history. Walks exact inclusive `fromId` pages capped at 1,000 rows each,
  up to four requests in flight, then validates every seam in ID order.
  The actual terminal page's right witness must still equal the independently
  probed anchor. Keeps typed prints, not all HTTP JSON pages. The archive and
  100,000-trade limits are unchanged.
- The candidate applies smaller independent transport limits: maximum **64
  total requests**, **8 MiB total response**, **256 KiB/page**, **64 KiB
  metadata**, **90 seconds overall**, **12 seconds to each response header**,
  and **5 seconds body inactivity**. Explicit cancellation and deadlines
  abort in-flight requests and prevent late publication; HTTP rate-limit or
  redirect responses fail closed without retry.

The genuine 1-second left probe for the above 30m+30m archive fixture returned
its exact previous aggregate witness **1818733759** (7.946 s measured from the
Linux public endpoint). The full same-window sequential trial hit the overall
deadline at **90.015 s**. The bounded anchored parallel trial ended after
**33.444 s** on a **12-second history-page header timeout**; it returned no
profile, partial payload, or chart. These are measured cloud transport
observations, not Android performance or proof that Binance cannot ever serve
the window. The vendor-archive probe remains the exact known reference.

An independently checked **narrower** ETHUSDT window did qualify over the real
production HTTPS client in the Linux environment: **2025-12-01 10:00–10:10
UTC**, two standard **5-minute** blocks. The adjacent witnesses were aggregate
IDs **1818733759 / 1818739416**; the same-window archive and REST candidate
agreed on **5,658 aggregate rows, 21,319 underlying IDs, and all 115 price-time
cells and first-witness IDs**. It took **9 HTTPS GETs, 687,258 response bytes
and 30.948 s**. Local oracle fixture SHA-256
`11798a70def41fdb2bbff30bdbae75768c3a57b23a62d4ffd8cecd4de07eafcd`.
This is transport-source qualification for one bounded historical window, not
mobile performance, reliability at all dates/providers or 30-minute coverage.

To reproduce the 5-minute comparison, rerun the archive recipe above with
`--end 2025-12-01T10:10:00+00:00 --block-minutes 5`, then in `flutter_app` run:

```sh
dart run tool/binance_tpo_rest_receipt.dart ETHUSDT /tmp/tpo/profile.json
```

## Narrow Preview entry

The Preview chart type selector offers **Time Price Opportunity · ETHUSDT
pilot** only on a qualified public ETHUSDT Spot chart. The form accepts an
explicit UTC start aligned to five minutes and a price row size; the close is
exactly ten minutes later. It rejects invalid or future inputs, and requests
the bounded REST path above. The initial start is the independently reconciled
historical example. It is not a promise of data for every other date.

The parent chart is preserved: cancellation, market/Replay context retirement,
source failure, or a nonmatching receipt does not navigate to the TPO view.
A qualified profile shows A/B marks only for actually witnessed cells, distinct
empty rows, and exact aggregate ID, contributing trade-ID bounds, print UTC,
and original print price on selection. It is read-only: no real orders, Pine,
Replay, quote inference, speculative historic prices, or broad TV parity.

The pilot's UTC form also provides a calendar day picker, an explicit hour plus
five-minute slot picker, adjacent ten-minute windows and a separate boundary
review for A, B and the exclusive end before fetching. Choosing a date does not
silently clamp the time; the user can see when a draft is not yet a closed
window. The Arabic 320dp widget journey verifies date/time selection across
midnight, disallows forward navigation through the cutoff, accepts Arabic
numerals for price bands and keeps the older A column before B while presenting
the actual witness for both. This is Flutter/Linux UI evidence, not Android
or TradingView parity.
