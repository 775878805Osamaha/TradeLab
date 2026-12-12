# Stage 11: raw path rejection and selection diagnostics

The Stage 10 synthetic CPU receipt contained unchanged native Kronos-mini output.
This stage independently recomputes candle-geometry violations from the native
rows, checks the receipt and every path SHA-256, and reconstructs only the
previously frozen **synthetic** origins. It does not open an evaluation holdout
or infer the upstream training cutoff.

```sh
PYTHONPATH=.:quant_lab python -m quant_lab.forecast_stage11 PRIVATE_STAGE10_NATIVE_GEOMETRY.json \
  --minimum-valid 2 --output stage11_geometry_report.json
PYTHONPATH=.:quant_lab python -m unittest discover -s quant_lab -p 'test_forecast*.py'
```

## Rules and outcomes

- An entire path is rejected if even one candle violates OHLC bounds,
  has nonpositive prices, or has negative volume/amount. Malformed structure,
  timestamps and nonfinite fields fail the whole input validation. Source
  rows and their original violation receipts remain unchanged.
- Sampling retries have a fixed budget with predeclared distinct seeds and
  stop once the minimum is met. The lazy sampler is unit-tested; **no new
  native inference** was used in this experiment. Distinct seeds do not imply
  independent paths. A shortfall produces no eligible ensemble; no duplicated
  accepted draws or projected OHLC values fill that shortfall.
- **41 / 72 paths** failed; **453 / 1,584 candles** violated at least one
  constraint. At the minimum of two valid paths, **11 / 24** origin/context
  pairs were available and **13 / 24** had no valid path at all. Across the
  11 surviving pairs and 22 horizons, **44 / 242** matched medians changed.
  Among those 44, the median absolute change was **323.62890625** in synthetic
  price units and the maximum was **1,211.416015625**.
- The 550 design cells are not executed in this run: valid paths are insufficient;
  even a complete synthetic ensemble would not authorize order simulation.
- No training-cutoff independence, market performance, execution fitness,
  profitability, or statistical significance is inferred.

## Close-only diagnostic comparison

CRPS in synthetic price units (lower is better), on the **same 11**
origin/context cases at each horizon. There are repeated contexts on the same
origin; do not read the columns as 11 independent trials. Baselines use only
closed prices available at each forecast origin.

| Horizon | Native closes, all draws | Accepted path closes | Persistence | Drift | Empirical log returns | Moving average |
|---:|---:|---:|---:|---:|---:|---:|
| 1 | 83.294 | 87.069 | 74.039 | 77.468 | 51.337 | 281.938 |
| 8 | 299.487 | 276.253 | 335.863 | 414.873 | 258.215 | 184.924 |
| 22 | 200.807 | 179.685 | 326.189 | 435.807 | 277.013 | 258.175 |

“Native closes, all draws” is a **scalar scoring control**, not approval
of native OHLC. The separate all-origin raw analysis covers 24 cells per
horizon and shows empirical returns ahead of raw Kronos at horizons 1, 8
and 22. Comparison between the full population and the surviving subset
confounds selection with forecasting accuracy, so the receipt reports both
and preserves missing coverage. The report includes MAE, RMSE, CRPS, Brier,
reliability bins and interval coverage for each matched stratum.

Constrained decoding has not been demonstrated for the pinned upstream model:
post-decode rejection estimates the distribution conditional on path validity,
not the unfiltered model distribution. A parameterization that predicts close
returns and independent nonnegative excursions from the body could enforce
geometry by construction, but is a different statistical model and requires
independent calibration and acceptance. The Stage 10 body-envelope transform
remains a display-only diagnostic.

Native diagnostic receipt SHA-256 (timing-free): `c7008cf1ecf98fcbac8fe363a03107ba46162a47d610fcadaf199959c3cfd84f`.
Stage 11 report SHA-256: `c7b00d33c6ba28c1b27fc9c2fafce1ce1743b911f8a418db73761ee86bb3a52d`.
