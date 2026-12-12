# Stage 12: public portfolio walk-forward audit

Offline, read-only diagnostic; no allocation or production approval is created.
It uses the existing next-open simulator, predefined risk/acceptance rules and
four strategy-family menus. The existing policy is neither edited nor bypassed.
The fee/slippage model is the existing additive notional cost, not order-book
slippage or a fee-tier forecast. The equal-sleeve comparator is not a deployed
portfolio or an optimization result.

## Protocol

- Verify all nine [official Binance Spot archives](https://data.binance.vision/?prefix=data/spot/monthly/klines/)
  for BTCUSDT, ETHUSDT, SOLUSDT, Jan–Mar 2025, 1h against their published SHA-256.
  Validate the common, fully closed UTC grid and use only the earliest 1,728 of
  2,160 public rows per market. The trailing 432 public rows per market were
  not parsed as candles or evaluated; the private sealed holdout was not read.
- Use four consecutive 216-bar evaluation folds (indices 864–1,728, half-open).
  Training is anchored, ending 48 hours before each fold opens. Signals may
  warm from observable previous prices, including the purged gap; those bars
  never produce test fills or evaluation returns. Earlier observations become
  available to later training folds; each fold's own observations do not choose
  its strategy. Start every evaluation fold flat and charge modeled final exit.
- For each fold, market and family, rank the 24 catalog variants on train only:
  1,152 fits in 48 market/family/fold groups. Use the existing acceptance rule
  first. When no cell qualifies, retain the train-best as a **non-approved
  diagnostic** rather than deleting failed tests from correction.
- Evaluate the unchanged chosen variant at independently reported 1×, 2× and
  4× total modeled execution costs (15, 30 and 60 bps per side). At 2× also
  evaluate one-parameter, one-grid-step neighbors, without using their OOS
  results for reselection. Generate a portfolio per family by allocating
  equally across the three market sleeves at fold start, then not rebalancing
  within the fold. The portfolio reinvests fold-ending wealth into the next
  fold; component sleeves are already closed and charged modeled liquidation
  costs. There is no other rebalance cost assumption.
- Choose the primary test **before evaluation**: 2× cost, 72-hour chronological
  block sums of log returns relative to zero, no blocks spanning fold resets,
  one-sided sign randomization. Nonzero blocks fewer than eight are flagged
  insufficient; they remain in the full 16-test Holm correction as p=1
  placeholders. Report 24-/168-hour sensitivity separately without promotion.
  Sign exchangeability is an exploratory null assumption, not proof of a
  stationary independent market sample. Multiple testing control only covers
  these 16 predeclared strategy-selector sleeves, not all prior studies.
  Parameters are not treated as independently significant strategies.

## Measured results

18 of 48 market/family/fold groups had an existing-rule-qualified training
variant; 30 had only unapproved diagnostic selections. Across the 16 primary
tests, six were too sparse and ten had Holm-adjusted p=1. No model passed this
audit or was promoted; the samples are not evidence of deployable edge.

| Three-market equal split | 1× compounded | 2× compounded | 4× compounded | Positive folds at 2× |
|---|---:|---:|---:|---:|
| ATR range expansion | +0.280% | +0.179% | -0.021% | 1/4 |
| Donchian breakout | -0.467% | -0.774% | -1.381% | 1/4 |
| Mean reversion | -2.156% | -2.996% | -4.645% | 1/4 |
| Time-series momentum | -1.454% | -2.789% | -5.395% | 1/4 |

Even the lone positive 2× aggregate was unstable across folds, negative at 4×
and had only seven nonzero primary blocks. Do not interpret it as a strategy
approval. The receipt records each fold's selected cell, training eligibility,
stress costs, trade counts, separate neighbor statistic, archive checksums and
statistical sensitivity. Values are research diagnostics, not trading advice.

Three same-process-environment CLI repeats produced identical result SHA-256
`bed3d332ff44e4a5e9238995a06dcfcf155dcbe490ce067e0491466d21bae1a3`;
wall time 4.105–4.614 s, median 4.308 s, for the walk-forward fit and evaluation
(no download or I/O; not a production latency claim). The isolated public
fixture test independently reruns the same complete audit. Synthetic unit tests
check fold boundaries, warmup, future-prefix invariance, exact sign
randomization and Holm's monotone adjustment.

```sh
# Keep nine source ZIPs and their official checksums in the same private folder.
python quant_lab/portfolio_walkforward_stage12.py /path/to/local/public-archives > audit.json
TRADELAB_STAGE12_PUBLIC_ARCHIVES=/path/to/local/public-archives \
python -m unittest discover -s quant_lab -p test_portfolio_walkforward_stage12.py -v
```
