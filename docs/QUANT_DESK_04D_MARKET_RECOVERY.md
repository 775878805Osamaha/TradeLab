# Quant Desk 04D: public Binance connectivity and freshness

The Desk L1 reader uses only Binance Spot market-data GETs to
`https://data-api.binance.vision/api/v3/ticker/bookTicker` for its existing
admitted symbols. No authentication, order endpoint, redirects, alternate
venue, stale fallback, or restriction bypass is used. The receipt's HTTP
Date is an observation time, not an exchange event time.

A single four-second deadline covers headers and the limited response body
per attempt. The request is abortable and only an I/O outage, deadline,
or HTTP 502/503/504 permits one recovery GET after 300 ms on the exact
same origin. The total request cap is approximately 8.3 s; the clock and
book checks still apply to the replacement response. Redirects, denied or
rate-limited responses, rejected/undated/crossed books and stale observations
fail closed without recovery. No cached receipt is returned as current.

The ticker WebSocket keeps its existing finite backoff/idle policy and
separate provider-pause rules. New streamed snapshots carry their bounded
exchange event and close clocks through the wire, batch and watchlist.
A streamed row expires independently at its five-second close-time limit,
even when another symbol keeps the socket live. Buffered packets are
rechecked immediately before publication. REST rows retain their existing
snapshot freshness policy and provider clock labels; retiring a stream
does not turn an old stream quote into a long-lived REST snapshot.

## Verification

The offline tests cover combined header/body deadlines and a late body after
abort, one same-origin recovery, no recovery on restrictions, stale recovery
data, buffered stale WSS data, per-symbol expiry, visible watchlist background
retirement/recovery, and unchanged paper/history boundaries. Existing WSS and
archive tests retain their own synthetic fixtures and independent scope.

Direct live REST and WSS/Spot-catalog opt-in probes were attempted from the
development runner and timed out; successful public live connectivity and
Samsung operation are **not** evidenced. The archive UI regression tests are
not a new end-to-end Internet archive-sync test. No device/APK or cTrader
permission changes were performed.

```sh
cd flutter_app
flutter test --no-pub --concurrency=1 \
  test/binance_desk_transport_test.dart \
  test/preview34_spot_ticker_feed_test.dart \
  test/preview34_spot_ticker_wire_test.dart \
  test/preview34_market_ticker_journey_test.dart \
  test/paper_desk_execution_test.dart \
  test/preview34_history_archive_test.dart
```
