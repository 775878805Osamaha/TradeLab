# Fixed-tick Renko projection (engine only)

A bounded, causal calculation is implemented for the **classic fixed-box** mode over authenticated source tick observations selected by a future caller. It takes exact positive integer price ticks in source order, starts its grid at the first observed tick, continues at +1 box, and reverses at +2 boxes from the previous close in the opposite direction. Each brick retains its originating event ordinal and timestamp. A price gap can render several bricks on one event but does not create several market events, an intrabar path, or executable prices. No partial/projection brick is emitted.

[TradingView’s Renko documentation](https://www.tradingview.com/support/solutions/43000502284-understanding-renko-charts/) distinguishes tick-accurate Renko from its chart-resolution close/OHLC construction. This implementation does not claim identical seed/grid, ATR, percent, close- or OHLC-based Renko, or pixel parity. For TradingView reference comparisons the pricing basis, seed, tick/lower-timeframe source, confirmation policy and venue must first be matched. No picker entry is enabled; the next integration is verified tick admission, variable event indexing, and a source-preserving display adapter. Broker/strategy execution must continue to use raw market events.

The maximum projected brick count is capped before allocation. Invalid or over-budget input changes neither the stream anchor nor the last committed source marker. Run `flutter test test/fixed_tick_renko_test.dart`.

## cTrader BID source boundary

MarketController has a DEMO-only historical method over the existing read-only BID tick endpoint. The active account context is asserted before and after verified symbol metadata, each tick page, and the isolated projection. The new path requires the account echo even when legacy tick views accept an older response shape. Truncated pages are split as before; an unresolvable same-millisecond truncation fails. The adapter limits its request to 100,000 source events and retains the pre-existing Renko output ceiling. The tick query and projection are separate; neither fills a source gap or invents less granular OHLC input.

The current gateway normalizes protocol price units E5 to a Float64 JSON number. The adapter accepts only a conservative injective range, verifies an exact round trip to the same price (no epsilon), and requires exact divisibility into the broker-confirmed symbol precision. Raw BID observations remain an immutable separate list indexed by each brick's source ordinal. The synthetic bars are not tradable and do not leave this data path through a chart picker yet. Tests exercise authenticated mocked response shapes and account retirement, not a live broker connection or desktop parity.

## Chart setting changes and individual-trade inspection

A tap pins the admitted individual Binance trade’s ID, UTC and ordinal in
the immutable source snapshot, together with its selected synthetic close.
Changing the box size preserves the same synthetic close if still emitted
by that trade, otherwise selects that trade’s final displayed brick. If the
trade does not produce a displayed event at the new size, the selected
readout is explicitly unavailable. Returning to the original eligible
size restores the original trade and synthetic close. The shared Range
view applies the same raw identity rule to its closing trade. A new source
snapshot retires the pin.

The search is only over the existing displayed event suffix (240);
the projection cap stays 4096. Trade prices are not inferred from
synthetic closes. The [TradingView Renko reference](https://www.tradingview.com/support/solutions/43000502284-understanding-renko-charts/)
likewise distinguishes brick levels from exact market prices, but its
timeframe/source choice is not assumed equivalent to this individual-trade
TradeLab mode. The optional Linux route capture reuses a bounded public
Binance individual-trade snapshot, not a live or device test.
