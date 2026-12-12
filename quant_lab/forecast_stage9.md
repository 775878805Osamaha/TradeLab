# Kronos: Stage 9 matched-origin CPU experiment

Run the Stage 9 probe with:

```sh
sh quant_lab/forecast_kronos_cpu_isolated.sh \
  PYTHON_ROOT CPU_SITE_PACKAGES MODEL_SOURCE_ARCHIVE AUDITED_MODEL_PACKAGE \
  MINI_CHECKPOINT_DIRECTORY TOKENIZER_CHECKPOINT_DIRECTORY > receipt.json
```

Use audited, local inputs only. The Linux launcher requires `unshare` and
`bwrap`; it clears its environment, isolates the network and process
namespace, mounts a narrow read-only file list, and drops capabilities.
The Python runner checks the archived sources against both the pinned hash
and the exact files to be imported. It verifies the local safetensors and
config hashes and the PyTorch CPU version. It does not install any package,
contact a broker, call a cloud API or access any holdout.

## Design

- Twelve synthetic origins: three each from up/low-volatility,
  down/low-volatility, sideways/low-volatility and sideways/high-volatility
  fixture recipes. Labels describe the known generating recipe, not a model
  predicting or retrospectively choosing market regimes.
- 32- and 96-bar suffixes of each identical closed input tape, one OHLCVA
  path per pinned seed (five) to 22 steps. Scores at steps 1, 4, 8, 12, 22
  reuse each path; only the past prefix and target timestamps reach the
  sampler. Four of the twelve origins are repeated with both contexts and
  every seed, with full unrounded path digests compared.
- Matched persistence, mean-log-return drift, 16-bar moving average, and
  an empirical distribution of historical horizon changes. Regime and
  aggregate results include MAE, RMSE, CRPS, Brier, directional accuracy
  (strict three-way sign), target 80% interval coverage, interval scores,
  interval width, and reliability bins with denominators. CRPS is empirical
  and not a finite-ensemble bias correction; the five model draws and
  empirical baseline sizes differ, and neither draws nor horizons should
  be treated as independent samples.
- The regular validation path refuses malformed OHLCVA. The native probe
  expressly enables a **close-only diagnostic** to finish the comparison
  while counting malformed candles and paths. It rejects nonfinite data,
  nonpositive closes, and mismatched timestamps even in diagnostic mode.
  No low/high/volume/amount is clamped or substituted; no trade simulation
  is performed. This distinction is necessary because a native draw
  produced an open below its low on the first strict attempt.
- The source/evaluation digest excludes timings. Latencies are host CPU
  observations, not Android measurements or an isolated contention-free
  benchmark. The synthetic tapes cannot establish profitability or data
  independence. The training cutoff remains unverified.

## Observed run

- 120 evaluated real inference calls (2,640 forecast candles), followed by
  40 repeat calls, reproducing all eight sampled path-ensemble fingerprints.
  Scored 50 context/horizon/regime cells including aggregate cells.
- 757/2,640 sampled candles failed geometry across 66/120 paths:
  603 highs below the candle body, 586 lows above it (counts overlap).
  This is a real checkpoint-output limitation on these fixtures, not a
  presumed bug in the training set or a claim about live market data.
  These paths cannot be treated as coherent full OHLCVA forecasts.
- Close-only MAE was below persistence in six of ten aggregate cells but
  below **all four baselines** in only two (32-bar context, leads 4 and 8).
  Empirical-history CRPS beat Kronos in nine of ten aggregate cells.
  Model interval coverage ranged from 1/12 to 10/12, with a nominal 80%
  interval. Neither point-skill nor calibration is established.
- 31.582 s primary experiment, median 272.846 ms per 22-step path,
  143.638–432.780 ms range, 397,256 KiB process peak RSS, with one PyTorch
  thread on a pinned CPU; another benchmark was active on the host.
- Timing-free digest:
  `f1290af1df28787fce528225346516c1394910f37bcd20486a16f95f9cd4711e`.
  Complete measured JSON receipt SHA-256:
  `4298e362e6fcda7ad582d17315e29dcba371bcade1d3c7ff2c5a0149147b5ade`.

This comparison neither reopens the reserved holdout nor supersedes the
pre-existing 550-cell synthetic P&L diagnostic. Market/prospective execution,
additional sample sizes, and a verified training cutoff remain outside this
evidence. Do not turn the observed synthetic geometry violation rate into a
live rejection-rate estimate.
