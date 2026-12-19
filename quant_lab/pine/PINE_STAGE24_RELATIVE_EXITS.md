# Stage 24: relative exit distance for Pine v5 and v6

Implemented in the offline broker: a filled single-position order can place
a named `profit` target and/or `loss` stop in whole multiples of the symbol
tick from the actual entry fill, not from the current mark. The migration
guide specifies that v5 ignores a related relative argument when an absolute
argument was supplied; the preexisting absolute route is preserved in this
case. In v6, when both prices are valid resting barriers on the same side of
the current mark, the broker selects the nearer one as the first expected
trigger. The existing bracket path, gap/slippage, partial quantity and
accounting logic then execute the selected physical prices. There is no new
persistent schema: authenticated checkpoints store the resolved bracket.

Boundary intentionally kept narrow: no relative bracket for an unfilled
entry, marketable relative pair, zero/negative/fractional tick distance,
trailing combination, margin/equity-sizing, verification-ticks profile or
pyramid lots. A simultaneously submitted competing relative reservation
fails closed. This is offline only.

Official semantics: [Strategies](https://www.tradingview.com/pine-script-docs/concepts/strategies/)
and [v6 migration, strategy.exit parameter pairs](https://www.tradingview.com/pine-script-docs/migration-guides/to-pine-version-6/#strategy-exit-evaluates-parameter-pairs).

The versioned public probes in `stage24/` are **not native receipts**. Obtain
native TradingView List of Trades using the same closed OHLC, chart symbol,
timeframe, dataset start, tick, fee and strategy properties in each run.
Set long and short margin to 0 in the TradingView Strategy Properties,
then run both long/short and relative-near/absolute-near switches. Publish no
private reference datasets. Compare trade entry ID, direction, quantity,
exit time/bar, actual gap/within-bar prices, and complete ledger ordering,
not merely net profit. Platform-native case should explicitly hold both
candidates resting on opposite sides of the close; if not, the local engine
fails closed rather than assuming an immediate trigger. Untouched AHV10
continues to use the original absolute exits.
