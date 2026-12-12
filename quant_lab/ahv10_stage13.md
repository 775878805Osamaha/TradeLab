# AHV10 full native historical state: data-vintage gate

The official TradingView Pine Logs export was captured from a separate unsaved
observer on standard TVC:GOLD 60m. SHA-256 of the unchanged archived Pine
source: `c56228d7c374848392823d0ab7be18fae31c64871b734f5cb576d75d06e504c7`.
The exact appended script hashes to
`ac37b65b3582cfb6ec7ecb5ea2a8136157fce4594f0f0d88733984013a10a3c6`.
The native profile showed 10,000 USD capital, 100% of equity, zero pyramiding,
commission and slippage, 1× in both directions, default four ticks per bar,
on-close evaluation, requested-price limit execution, and no order delay.
All 87 typed defaults in the pinned source match the archived workbook.
No source, private prices, or native state rows are included in Git.

The downloaded file contains 5,743 messages: one header, 5,741 paired or
final-singleton messages, and one footer. It expands to 11,481 contiguous
candle indices and binds to every archived timestamp edge from
2025-01-01 23:00 UTC through the archived cutoff. The observer records
18 native evaluation fields and five main-chart OHLCV fields. The archived
Pine evaluation has local equivalents for 16 fields; pending order book,
effective stop threshold, and actual intrabar equity path still cannot
be observed through this probe. Main-chart vintage is checked independently
of indicator/evaluator state, and does not assert the vintage of either
requested feed.

## Reproduction, without republishing data

```sh
python quant_lab/ahv10_native_state.py --source /private/ahv10.pine \
  --start 0 --end 11481 --pack-pairs --include-ohlcv \
  --private-output /private-receipts/full-state-and-feed.pine
python quant_lab/ahv10_state_receipt.py compare \
  --observer /private-receipts/local-observer.json \
  --original /private-receipts/original-extended.json \
  --feed-fixtures /private/original --feed-extension /private/extension \
  --native /private/full-native-logs.csv \
  --private-output /private-receipts/full-state-and-feed-diff.json
```

The strict comparator writes a private diagnostic and fails when a chart
input changed; coincident timestamps are not a claim of identical data. The
archives remain immutable. At the first equity discrepancy, the contemporaneous
chart closing-price delta, multiplied by the unchanged position size,
accounts for the displayed equity delta. Other differences are not assigned
to that cause without a controlled replay. Close-to-close equity drawdown
and maximum drawdown inside the broker model remain separate metrics.

## Observed strict comparison

Against the frozen local replay, 183,511 of 183,696 evaluation fields
matched at the stated absolute tolerance; 185 differed. Buy/sell,
position size, realized net profit, open/closed trade counts, liquidation
price, and the exit-update request flag each matched on all 11,481
bars. Evaluation-equity peak-to-trough is 1,829.00230 USD on both.
The native terminal strategy maximum drawdown is 1,835.99630 USD,
agreeing with the scoped intrabar reconstruction, not the prior
close-to-close value.

The main-chart price/volume comparison found 217 changed values on 112
bars (56 opens, 53 closes, 108 volumes; no high/low changes). On the
first difference the same position of +3.1 units is marked at different
closes; the mark-price delta accounts for the first 0.26350 USD equity
difference. Because the locked and fresh inputs differ, the strict
full-state gate deliberately refuses a parity verdict. The separate
locked original and extended private acceptance gates still pass
without altering either reference.

An optional causal probe replays the separately captured chart values
in memory while retaining the original requested feeds and settings.
It never replaces private fixtures or returns a graded parity flag:

```sh
python quant_lab/ahv10_state_receipt.py intervene-chart \
  --fixtures /private/original --extension /private/extension \
  --source /private/ahv10.pine --native /private/full-native-logs.csv \
  --private-output /private-receipts/counterfactual-main-chart.json
```
