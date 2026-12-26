# Stage 14: forward family search and independent signal witness

Reuses the Stage 13 verified official Binance Spot BTCUSDT hourly January
2025 fixture. The archive ZIP has checksum
`e7f2aaa5396a8062a57ab29ce9fab2d76b2c84ec58815d4ab7b3fe16f78c7118`;
only the first 595 closed rows enter parsing or research, with source digest
`0f5836f30164b475e79b972d3a0b2d1b1ac64af34544f26650abf8b209f98dac`.
The public archive tail (149 rows) is excluded. No private holdout, provider
credentials, or trade route is read by this witness.

## New evidence

- Four disjoint forward development scoring windows follow expanding
  training prefixes and a five-bar embargo. No position, cash or indicator
  warm-up state is carried from training into the independently scored
  validation segment. This cold-start convention is deliberately
  conservative, not continuous walk-forward execution.
- For each family and fold, rank the fixed 24-combination catalog using
  training at 2x baseline cost and use canonical parameters to break ties.
  Keep a diagnostic finalist even if the training screen rejects it; mark
  the failure rather than interpreting it as a promoted strategy.
- An independently written one-bar signal oracle matched all 57,120
  candle-by-variant targets across 96 variants. Another 372,864 target
  comparisons at predeclared prefixes agreed. These are signal diagnostics,
  not independent execution-engine parity or an exhaustive proof for every
  market, timeframe and signal type.
- Three of sixteen fold/family choices passed the training screen (two
  time-series momentum and one mean reversion), zero passed the validation
  screen at both base and 2x costs, and no candidate was promoted.
- Fault tests change future bars or embargo rows; those changes did not
  affect selection/evidence before their cutoff. The diagnostic rejects
  complete archives passed as development, missing bars and disagreements
  with the independent oracle. Existing sealed judge, paper broker, risk
  limits and 13-role permissions are untouched.

All six focused tests passed with the optional verified archive. Two CLI runs
with different Python hash seeds produced the same output file digest
`b9cbe36c491be355f141d6d9e75cba6d1fd0378e87749594da9ee56945715f82`.
The inner report digest is
`5cfe3d740e5cd3825b5918a990c8b7478474b637a1e7b04d1d2cbf3d8b295b6d`.

```sh
python quant_lab/research_walkforward_stage14.py /path/to/archive-directory \
  --acquired-utc '2026-12-10T09:13:06+00:00' --output /tmp/stage14-walkforward.json
TRADELAB_STAGE14_ARCHIVES=/path/to/archive-directory \
python -m unittest discover -s quant_lab -p test_research_walkforward_stage14.py -v
```

### Reproduce an owner-local rolling receipt

After a development-only fixed-catalog receipt has already been recorded
by `intent_walkforward.py ... run`, verify it numerically with:

```sh
python quant_lab/desk_walkforward_reproduction.py --root /path/to/owner-workspace EXPERIMENT_SHA256
```

This command opens the existing workspace and database read-only and
acquires the existing single research worker lease. It reopens the exact
admitted development plan and data, rechecks all window fingerprints,
and reruns the rolling refit, cost cases, and frozen-first-fold benchmark
with the current pinned implementation. It refuses any result that differs
from the saved canonical report, even if the edited report's internal
hashes are consistent. The returned ranges are zero-based and half-open;
the embargo intervals contribute to neither fitting nor forward scoring
within their fold. The command writes no receipt and requires original
admitted data to remain available.

This is **same-engine deterministic reproduction**, not cross-engine
validation, execution of the Pine intent's strategy, an independent
Holdout verdict, or trading approval.
