# Stage 22: constrained market pyramiding close attribution

An explicit `close_entries_rule` now selects `FIFO` (the unchanged default)
or `ANY`. The simulator uses the [official TradingView definition for how
market closes select lots](https://www.tradingview.com/pine-script-docs/concepts/strategies/#closing-a-market-position)
and the [native declaration rule](https://www.tradingview.com/pine-script-docs/language/declaration-statements/#close_entries_rule).
This is scoped **offline** support, not a claim of native execution parity.

- FIFO uses the linked ID to determine order quantity but reduces the oldest open
  lot first, even if the lot has a different ID. ANY targets the named lot(s).
- ANY supports `strategy.close(id, qty=...)` for a uniquely named open lot and
  full close across same-ID lots. An ambiguous partial close across multiple
  same-ID lots fails closed, rather than inventing their native priority.
- The bounded historical market profile allows pyramiding 2–8, one order per
  bar calculation, fixed positive quantities and same-direction lot admission.
  Commission allocation and signed position/weighted average remain per lot.
  Market slippage and default next-open vs on-close processing use the
  pre-existing broker. No real orders or account access.
- `strategy.closedtrades.entry_id(n)` now observes the entry lot ID or `na`
  for an out-of-range integer index, including before the first closed trade.
- Multiple linked price brackets, reversals, native symbol/broker restrictions
  on ANY, fraction rules specific to an instrument, advanced margin, native
  trailing, intrabar recalculation and Bar Magnifier are not certified by this
  change. ANY with the legacy non-pyramiding profile remains unsupported.

## Repeatable local and native checks

The private archived TradingView BTCUSDT 5m candles are an input, **not**
an original output reference. The generator runs independently for Pine v5
and v6, each cap from 2 to 8, and FIFO/ANY: 28 cases in total, long/short,
at-cap rejection and partial close, exact lot order, quantity and exit lane
checked against an independent rule-specific oracle. Use the same source on
TradingView to obtain a separate timestamped Pine Logs export; each log row
carries its dialect, cap, rule, candle time and applicable observed fields.
The comparator rejects wrong or incomplete captures and will not infer
unobservable fills from differences.

```sh
python quant_lab/pine_close_rule_stage22_probe.py --version 6 --cap 2 --rule ANY > /tmp/any-v6.pine
python quant_lab/pine_close_rule_stage22_probe.py --market /private/sealed-market.json --all-local
python quant_lab/pine_close_rule_stage22_probe.py --market /private/sealed-market.json --version 6 --cap 2 --rule ANY --native /private/tradingview-logs.csv
```

Use a standard BINANCE:BTCUSDT 5 minute UTC chart (not Heikin Ashi or another
feed). Capture from December 8, 2026 00:00 UTC for the selected window, keep
execution defaults, and do not override script Properties. Strategy orders are
guarded by the selected timestamp rather than the loaded left edge. Market
price/volume equality is still required; feed revisions produce differences.
Native renderer failure prevented fresh successful captures in this batch;
the source, comparator and local results do not replace original native logs.
