# AHV10 Stage 11 acceptance scopes

The original and extended historical archives are two independent opt-in
acceptance scopes. Each is read-only, runs offline and requires the exact
original source and native TradingView evidence owned by the user.

| Scope | Gold 60m / 120m / silver 60m | Native close rows | Local fills | Native strategy observations |
|---|---:|---:|---:|---|
| Original | 11,298 / 5,895 / 11,298 | 234 | 453 | 2,673 fields over the separate 297-bar observer scope |
| Extended | 11,481 / 5,990 / 11,481 | 238 | 461 | Same 297-bar native receipt by default; new probe coverage is separately evidenced |

The extended gate pins the source, market feeds, 87 workbook Inputs, cutoff,
238 native display-rounded ledger rows, 461 local fills, 15 margin events
and exact semantic receipts for the earlier 234 closes, 453 fills and 15
margin snapshots. It rejects modified calendars and signed quantities even
when the ledger cardinality is unchanged. Canonical-prefix SHA-256 uses
UTF-8 JSON, ordered arrays, sorted object keys, compact separators and
decimal strings, excluding wall time and parent diagnostic fields. The
private report contains all rows and per-frame snapshots. Price comparisons
are exact; fees/P&L use half a cent per exported row. The 21 independent
Strategy Tester checks compare unrounded local sums/ratios directly with
the official workbook for all / long / short trades: count, net, gross
gain, gross loss, profit factor, profitable %, and reported Expectancy. Each of the 238
displayed cumulative-P&L observations is separately aligned to the
native workbook trade number, side and exit timestamp. The maximum
absolute cumulative-P&L difference is 0.00500 USD; final realized
equity is 12,006.46950 local versus 12,006.47 displayed. This curve is
only the closed-trade-leg curve, not the marked curve on every bar.
The native fill count
is not inferred from the local 461.

Private harness:

```sh
TRADELAB_AHV10_FIXTURES=/private/original \
TRADELAB_AHV10_EXTENSION=/private/extension \
TRADELAB_AHV10_SOURCE=/private/ahv10.pine \
TRADELAB_AHV10_ACCEPTANCE=1 TRADELAB_AHV10_EXTENDED_ACCEPTANCE=1 \
python -m unittest discover -s quant_lab -p 'test_ahv10*.py'
```

Request a separate receipt (new private path outside checkout/fixtures):

```sh
python quant_lab/ahv10_native_extension.py --fixtures /private/original \
  --extension /private/extension --source /private/ahv10.pine \
  --private-output /private-receipts/ahv10_stage11.json
```

## Scope of the official drawdown values

- **Close-to-close:** realized cash-equity after each of the 238 matched
  closed legs (including partial margin exits) yields 1,779.21230 USD,
  within 0.00230 USD of the official 1,779.21.
- **Intrabar:** the documented four-node OHLC path clipped at each
  observed close, marked only from the actual entry on the bar close,
  yields 1,835.99630 USD across 223 positions and 13,823 samples. This
  is within 0.00370 USD of the official 1,836.00. A margin clip reduces
  the quantity for only the remaining part of the path. The auditor
  fails on an unverified fill order, same-price ambiguous margin node,
  incomplete lifecycle, ties on exit bars, nonzero fees or entry away
  from close. It cannot support broader broker semantics from this result.
- **Bar-end mark:** local valuation at every candle end is 1,829.00230
  USD. It is a third series, not a substitute for either official metric.
  Matching the two published maxima does not establish curve parity,
  observed native ticks, or stability for another symbol/profile.

## Native full-window state acquisition

Use the chart's official Pine Logs export on **TVC:GOLD 60m**, standard
candles, with the archive origin at **2025-01-01 23:00 UTC**. Exchange time
zone is America/New_York even when display timezone is UTC. Start with the
pinned 87 input values and archived Strategy Tester Properties, especially
100% of equity for sizing, USD account, 10,000 initial capital, 100% margin
both ways, no fees or slippage, default detail, and process on close.
Sizing is not inferred from the source declaration. Use an unsaved scratch
editor or a separate private copy (never save over the original). Download
each chunk separately:

```sh
python quant_lab/ahv10_native_state.py --source /private/ahv10.pine \
  --start 0 --end 4000 --private-output /private-receipts/observer-0-4000.pine
# Repeat for [4000,8000) and [8000,11481).
```

The suffix cannot place orders or change input defaults and refuses any source
whose bytes differ from the locked original. The three chunks should preserve
the same first loaded bar and settings. The parser binds absolute indices and
bar open/close edges to the locked data, rejecting duplicates, truncation,
shifted origin, bad numeric fields and missing sentinels. Append the ordered
exports to the private CLI command with
`--native-state /private/chunk1.csv /private/chunk2.csv /private/chunk3.csv`.
Use `--native-state-window START END` to explicitly separate partial evidence;
its coverage is reported and never counted as the full archive.
Local replay runs separately with the non-trading diagnostic plots and must
produce the same closes, fills and margin events as uninstrumented replay.

The receipt distinguishes confirmed Pine evaluation state from post-fill
broker state. Native equity, net/open P&L, position size/average, counts,
signals, raw stop, target, liquidation threshold, and close-evaluation
peak-to-trough are attempted with scope/field coverage and the first actual
mismatch. An exit-update request is only a boolean from the source condition,
not a snapshot of pending orders. The native Python gate does not claim a
full native state match when these files are missing. Native liquidation
price is not the effective protective stop. Capital held and maximum
drawdown are captured as native values, not substituted with other local
fields. Margin required/available funds are a labelled 100%-margin
close-mark calculation, not native broker internals. Evaluation equity
drawdown, local post-fill close-mark drawdown, and official Strategy Tester
close-to-close and intrabar metrics remain separate. Unexposed pending
orders and the native intrabar-equity trajectory cannot be inferred from
closing-only logs.

Primary references: [TradingView Pine strategy namespaces](https://www.tradingview.com/pine-script-docs/concepts/strategies/) and
[TradingView margin thresholds](https://www.tradingview.com/support/solutions/43000717375-how-to-simulate-trading-with-leverage-in-pine-script/),
[close-to-close drawdown](https://www.tradingview.com/support/solutions/43000773376-max-drawdown-close-to-close/),
and [intrabar drawdown](https://www.tradingview.com/support/solutions/43000681690-max-drawdown-intrabar/).
