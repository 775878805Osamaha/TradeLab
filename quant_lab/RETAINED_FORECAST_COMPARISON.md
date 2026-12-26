# Read-only retained forecast comparison

The workflow uses the existing Stage 12 replay scorer to summarize one
previously witnessed synthetic Kronos-mini archive. It does not load
Kronos, run inference, create market candles, open Holdout, or execute orders.
It has no model provider or mobile UI. TimesFM remains unintegrated.

```sh
PYTHONPATH=.:quant_lab python -m quant_lab.retained_forecast_comparison
PYTHONPATH=.:quant_lab python -m quant_lab.retained_forecast_comparison --archive LOCAL_STAGE12_SYNTHETIC_ARCHIVE.json
```

Omitting the file produces an explicit `archive_not_supplied` state, not an
empty zero-score run. The Linux reader rejects symlinks, non-regular files,
and inputs larger than 4 MiB; it verifies the exact file and payload digests
recorded in [Stage 13](forecast_stage13.md) before rescoring. The digest checks
admission to this one previously recorded archive, not vendor authentication.
No raw prediction prices, candles, model weights, or file paths are emitted.

The output includes exact synthetic origin/context identities, five-minute
interval, 22 lead horizons, strict coverage, and both per-policy and common
cohorts. Each context/horizon/regime row keeps its denominator and actual
scores against history-only persistence, drift, moving average and empirical
returns. Missing matched cohorts are null. MAE, RMSE, CRPS and interval
metrics are computed in the synthetic price units; Brier scores are for
“strictly above origin close.” The close-only policy does not claim valid OHLC
paths; overlapping horizons are descriptive, not independent market evidence.

This change does not replay the retained native archive on the current
environment. Tests use generated, origin-only fixture paths with the real
Stage 12 scorer and a test-only pin override; they reject malformed
coordinates and different or rehashed source bytes. This is a diagnostic
reader, not a current model performance claim, deployment gate or
recommendation.

### Optional direction reliability and skill

Add `--direction-calibration` to the existing archive command to include
matched-cohort direction reliability. The default output is unchanged. Every
calibration cell has the same origin/context support for all three policies and
all baselines, with context, horizon, trend, volatility, and sample count.
The event remains strictly above origin close; a tie is not an up event.
The five equal-width probability bins report count, mean forecast probability,
and observed up rate (null values for an empty bin). The mean absolute bin
gap weights each occupied bin by its sample count; it is a descriptive summary,
not a measure of significance.

Each baseline has its Brier loss, the absolute advantage (baseline loss minus
retained-path loss), and relative skill (advantage divided by baseline loss).
Positive skill means lower loss on the same matched cases; a zero baseline
loss makes relative skill undefined, not zero. Do not compare skill across
different sample supports or turn it into a recommendation. Relative skill is
not emitted for the retained paths compared to themselves.

The feature only replays saved draws in the already admitted synthetic archive.
There is no probability export per specific forecast, model run, market
accuracy claim, interval independence, final Holdout result, or new model
dependency. A missing archive remains unavailable; a zero-size shared cohort
has no calibration. Tests exercise the real archive replay scorer with
test-only pins and replace the future labels in either direction: observed
rates and Brier losses may change, not cohort membership, causal regimes,
probability bin counts, or the probabilities in those bins.
