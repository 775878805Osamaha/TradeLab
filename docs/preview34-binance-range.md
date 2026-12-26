# Range Bars from an admitted Spot trade snapshot

Preview opens an isolated Range Bars route only after its public read-only
provider admits an actual Binance Spot trade window. It uses Binance's
[Recent trades list](https://developers.binance.com/docs/binance-spot-api-docs/rest-api/market-data-endpoints#recent-trades-list)
and the symbol's exchange price increment. It does not treat grouped trades
or OHLC extrema as a verified intrabar sequence. The recent trade request is
bounded to 1,000 rows, with a captured cutoff, contiguous trade IDs, ordered
UTC, strict tick grid and verified symbol identity. If any check fails, the
main chart remains unchanged.

Ranges accumulate real observations to the selected minimum number of
exchange ticks. Large unobserved price gaps never add phantom bars. The
unfinished bar is not shown as confirmed, and the crosshair reports the exact
source close, time and trade ID. This is an on-demand recent snapshot, not a
live feed, complete history, paper trading, Pine or Replay. No private broker
session is needed. The native Android and TradingView chart results remain
unqualified.

The same admitted individual-trade snapshot also powers a separate
Traditional Renko Preview. Its fixed grid starts at the first qualifying
trade in that snapshot, continues by one box and reverses by two. A price
jump may cross more than one synthetic level; each resulting brick is
distinct and retains the same actual source trade as its witness. The
view shows at most 240 recent bricks and fails closed if a projection
would create more than 4,096 for the snapshot. No unobserved trade,
artificial wick, or execution price is added. This seed and jump policy is
not a claim of native TradingView parity.
