# Stage 12: bounded native resampling and close-only diagnostics

Run the pinned CPU sampler with the exact audited local artifacts from Stage 10.
The shell launcher clears the environment, mounts only required read-only source
and dependencies, drops capabilities, and uses an isolated network namespace.
It has no market input, broker access, or evaluation holdout. It tests actual
Kronos-mini inference against deterministic **synthetic** inputs.

```sh
sh quant_lab/forecast_stage12_isolated.sh PYTHON_ROOT SITE PINNED_MODEL_TAR MODEL_SOURCE_DIR MODEL_CHECKPOINT TOKEN_CHECKPOINT > native.json
PYTHONPATH=.:quant_lab python -m quant_lab.forecast_stage12 native.json scored.json
PYTHONPATH=.:quant_lab python -m unittest discover -s quant_lab -p 'test_forecast*.py'
```

## Hypotheses and controlled comparisons

- Twelve synthetic origins, each with two closed-prefix lengths (32 and 96).
  Each origin/context first draws exactly the three seeds from Stage 10.
  For a cell whose first three paths provide fewer than two complete valid
  OHLCVA paths, draw up to two more prespecified distinct seeds and stop
  once there are two. Different seeds do not assert path independence.
- A path counts as geometry-valid only if **all 22 candles** validate. No
  projection, clipping, or copying accepted paths to obscure failures.
  Digest the untouched inputs and outputs; retain the evidence of each
  attempted path separately from the selection decision.
- A separate experimental scalar adapter extracts only positive finite close
  values; it does not read open, high, low, volume or amount to score the
  path. It checks the frozen target time grid and provides **no OHLC candles
  for execution**. This is alternative scoring of the same model, not
  constrained decoding, calibrated geometry, or a differently trained model.
- Compare the geometry-free scalar, strict base, and strict retry policies
  on all available cells **and the same surviving 11 cells**. Report missing
  coverage using the full 24-cell opportunity denominator. Count minimums 1,
  2 and 3 over the same captured draws; these are sensitivity counts, not
  simulations of new adaptive retry policies.
- For each policy, the descriptive grid evaluates 22 horizons × 25 direction
  thresholds on the same synthetic paths, reusing their medians. Each cell
  contains forecast availability, selected forecasts, hits, accuracy and
  selection coverage. Ties are unselected; a realized flat close misses a
  selected rise/fall. This is **not** backtested P&L, stop or target simulation,
  cost-adjusted evidence, or 550 independent experiments.

## Evidence

All **72** base path digests exactly reproduce the Stage 10 native CPU probe.
Of **26** new retry draws, **one** extra path passed geometry, but it did not
bring that cell to the required minimum of two. Measured coverage:

| Required complete paths | Base (out of 24) | With observed retries (out of 24) |
|---:|---:|---:|
| 1 | 11 | 12 |
| 2 (sampling rule) | 11 | 11 |
| 3 | 9 | 9 |

The geometry-free close adapter covers 24/24 only for the scalar research
comparison. On the same 11 matched origin/context cells, CRPS is:

| Lead | All native closes | Strict base | Strict after retry | Empirical log returns | Persistence |
|---:|---:|---:|---:|---:|---:|
| 1 | 83.294 | 87.069 | 87.069 | 51.337 | 74.039 |
| 8 | 299.487 | 276.253 | 276.253 | 258.215 | 335.863 |
| 22 | 200.807 | 179.685 | 179.685 | 277.013 | 326.189 |

At lead 8 and 25 basis points, the scalar variant hit 4/10 selected
opportunities, selecting 10/24 cells, and the strict variant hit 1/2,
selecting 2/24. The strict accuracy is based on a much smaller selected
subset and is **not** evidence of improved direction prediction. The full
receipt includes matched and unmatched MAE, RMSE, CRPS, Brier, interval
coverage and reliability bins with the causal persistence, drift, moving
average and empirical-log-return baselines.

Observed wall timing across 98 draws on one CPU run: median **234.656 ms**,
p95 (lower empirical index) **470.239 ms**; peak process RSS **406,664
KiB**. These are diagnostic timings, not SLA measurements. The canonical
native payload SHA-256 (excluding timings) is
`b2bf5b862abde619c8c6da965ae5e815169e9ad3d6bbaf93969a17f968cf0264`.
Scoring receipt SHA-256 is
`1e1491cdb9aebd1316dacbe826951befe7cc8dcc8ad4169b0077c97f17b2baf9`.

**Decision:** keep both variants restricted to research. The native OHLC
coverage shortfall is material; the scalar alternative cannot generate
tradable paths, and the upstream training cutoff remains unverified.
The 550-cell execution gate stayed closed. No source-market trading claim,
paid service, order, or holdout access occurred.
