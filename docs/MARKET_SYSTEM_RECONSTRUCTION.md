# TradeLab public market reconstruction

This batch uses the existing Flutter Preview shell. No APK, order interface,
exchange keys, private account data, new hosting or broker permission changes.

## Product paths

- **Discovery and search:** admitted Binance Spot USDT pairs only on Markets;
  exact/prefix ranking, page limits, Favorites and active watchlist views. The
  broader Watchlist retains its existing instrument categories without
  implying that Binance provides broker instruments. Exact-symbol admission
  uses Binance exchangeInfo when the full catalog is waiting or unavailable.
  A provider access/rate refusal is not a signal to try another host.
- **Quote and history transport:** fixed Binance [public market-data only HTTPS
  and WSS origins](https://github.com/binance/binance-spot-api-docs/blob/master/faqs/market_data_only.md).
  Catalog, REST snapshots, ticker stream, and the chart's own closed-candle
  path share identity and timestamp constraints, not duplicate caches or order
  credentials. Filters retire network scope; a user retry cannot overlap a
  draining request. A bounded reconnect backoff does not spin on brief
  flapping, throttling or network refusal.
- **Prices:** latest reportable quote, exact source time, 24h change and volume.
  Bid, ask and decimal spread are shown in quote details when supplied by the
  same admitted provider update. Crossed, stale and malformed values are not
  synthesized or painted current. Quality counts derive from visible rows.
- **History manager:** existing reviewed Binance BTCUSDT/ETHUSDT 1m archive
  and read-only worker, with known window, explicit refresh/retry and distinct
  transport/verification outcomes. Earlier verified content may remain
  available with an explicit notice when a later request fails. This does not
  claim arbitrary-token historical archives, nor change local resource bounds.
- **CCXT:** optional pinned Linux public adapter. See
  [its execution contract](../quant_lab/CCXT_PUBLIC_MARKET.md). It is not
  Android's market transport, neither an order router nor an alternate
  venue automatically chosen by the mobile app.

## Verification

Normal CI runs controlled offline/adversarial fixtures. They do not count as
live market evidence and no fixture is installed in the app. The separate
opt-in path accepts untouched provider records; the Flutter harness uses
production decoders and a local replay of the observed transport response,
not network availability in a widget-test runner.

    python scripts/capture_spot_market_journey.py /tmp/spot-journey.json --symbol SOLUSDT
    cd flutter_app
    TRADELAB_VERIFIED_MARKET_CAPTURE=/tmp/spot-journey.json flutter test --no-pub       test/preview34_market_verified_journey_test.dart

The harness verifies discovery, adding to built-in Favorites, showing the
provider price/status in Watchlist, and opening a chart with a full confirmed
closed-candle window. A capture may fail on an unavailable provider or local
network. Do not substitute generated quotes or candles. Linux app screenshot
and public endpoint receipts are not Android/Samsung/EP37 qualification.
