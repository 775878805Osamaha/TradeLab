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
