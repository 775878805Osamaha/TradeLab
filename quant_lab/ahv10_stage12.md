# AHV10 late-arriving native state comparisons

## One native export where the archived origin is available

Generate the append-only scratch observer with `--start 0 --end 11481
--pack-pairs` to capture two consecutive rows per newline-separated log
message, plus header and footer. That is 5,743 historical Pine Log events
at most, under TradingView's [10,000-position historical display limit](https://www.tradingview.com/pine-script-docs/writing/debugging/).
The native downloader must preserve each multiline message in its CSV
record; the importer rejects truncated or misordered output. If that
UI path truncates the newer packed messages, use the three shorter
unpacked chunks instead. This cannot extend actual chart history, which
has its own limit. Do not substitute a different first loaded bar, Deep
Backtesting, or a different chart profile.

```sh
python quant_lab/ahv10_native_state.py --source /private/ahv10.pine \
  --start 0 --end 11481 --pack-pairs --private-output /private-receipts/full-observer.pine
```

Use the official Pine Editor menu to open a saved private or recently used
script; the [Source code button](https://www.tradingview.com/support/solutions/43000711497-how-to-create-a-new-script/)
is useful when the existing chart exposes the code.
Verify the pinned source before adding the observer, and use a temporary
draft, not a published script or saved update of an existing strategy.
Confirm TradingView chart origin, symbol/timeframe and the Stage-11
property profile. A receipt from another date range is not an equivalent
strategy instance.

## Compare independent evaluations

Run the original extended acceptance and the local observer preparation
as separate private processes. The first holds the stage-11 strategy
grade and the second validates all 2,673 previously pinned observations
before storing aligned local evaluation snapshots. A process receipt
contains a runtime source digest; discard it rather than comparing
across a new runtime revision. Neither process calls TradingView.

```sh
python quant_lab/ahv10_state_receipt.py prepare --fixtures /private/original \
  --extension /private/extension --source /private/ahv10.pine \
  --private-output /private-receipts/local-observer.json
```

Compare archived native Pine Logs after they arrive, without any additional
replay. Supply the strict original-extended acceptance receipt, as execution
must match all 238 closes, 461 fills and 15 margin events before a snapshot
is credited. The prior realized-equity curve and Strategy Tester drawdown
checks do not substitute for native state evidence.

```sh
python quant_lab/ahv10_state_receipt.py compare \
  --observer /private-receipts/local-observer.json \
  --original /private-receipts/original-extended.json \
  --native /private/chunk1.csv /private/chunk2.csv /private/chunk3.csv \
  --private-output /private-receipts/full-evaluation-diff.json
```

For a first native export on a strict subset, add explicit
`--window START END` (zero-based, end-exclusive) and supply only files
which exactly cover that interval. The summary shows `full_archive`
false, and a mismatch returns a failing exit code after writing the
private receipt. Two native metrics (capital held and native max
drawdown) have no verified equivalent local state column; this is
reported rather than substituted. Data and evidence stay outside Git.
