# Stage 24 — opt-in Binance Spot recovery witness

Existing diagnostic and live execution defaults are unchanged. No new data
source, proxy configuration, fallback host, authentication, account access or
orders. Use the existing official [market-data-only routes](https://github.com/binance/binance-spot-api-docs/blob/master/faqs/market_data_only.md).
See the [official sequence and snapshot bootstrapping rules](https://github.com/binance/binance-spot-api-docs/blob/master/web-socket-streams.md#how-to-manage-a-local-order-book-correctly).

`--recover-once` runs two bounded mechanisms:

- **Private bootstrap catch-up.** A late REST snapshot can be bridged by a contiguous
  already-received queue without exposing an old book. Publication stays blocked
  while warm-up drains. Only the initial receive-to-snapshot fence can extend
  to 25 seconds (30-second absolute bound for configured clock budgets); the
  original per-event age, inter-arrival constraints, gap checks, snapshot range,
  crossed-book checks, generation fence and published quote TTL are not loosened.
  Freshness for the actual publication is checked against the current clock.
  A five-second catch-up deadline includes draining the already bounded queue.
- **Same-route reacquisition.** Retry at most one full official combined wire
  across the entire experiment, one second after the old generation is closed
  and only when no quote survives. Retain the last published sequence watermark.
  Reacquire only on explicit transient network, allowed transient HTTP, sequence
  resynchronization or liveness failures. No retry to evade rate limits, geo/auth,
  explicit proxy refusal or redirects; no retry on malformed messages, crossed
  books, queue pressure or a healthy completed peer. The failed attempt stays
  in the receipt; recovered planned holds cannot disguise it as a clean first
  attempt.

Controlled same-deck results: late snapshot sequence 100, four timestamped
contiguous diffs 101–104, 9 seconds between first capture and snapshot receipt.
Original policy rejected the stale initial bridge and published zero. The
opt-in mode processed three deltas privately and published only fresh 104,
with no stale quote or sequence error. The same test with a removed sequence
blocked publication. A distinct forced disconnect fixture starts with a
verified prior sequence, fails the first reacquisition, and recovers with a new
generation while enforcing the old watermark and recording the transitional
blackout. No source claims follow from deterministic fixtures.

Read-only operator test (development environment, no live app changes):

    PYTHONPATH=quant_lab python -m binance_attributed_research evidence.json \
      --hold-seconds 10 10 --disconnect-seconds 3 --rest-deadline split --recover-once

A healthy held connection and verified recovery are distinct. Cloud proxy
route outcomes do not prove an origin outage or on-device readiness.
