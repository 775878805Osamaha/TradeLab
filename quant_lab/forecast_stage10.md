# Stage 10 Kronos: raw geometry provenance

This diagnostic locates whether the malformed candle geometry seen in Stage 9
is present in the model's raw native output or introduced when TradeLab
converts it. It is independent from acceptance of the forecasting model,
independent of broker/risk decisions, and does not read any market or holdout.

Run `forecast_kronos_geometry_isolated.sh` with the same six audited local
inputs as the [Stage 9 launcher](forecast_stage9.md). The single-thread CPU
probe runs in a clean, no-network, read-only mounted subprocess. The source
archive, checkpoint, tokenizer and runtime are pinned to the prior probe.

1. Subclass the official predictor only to capture the return value from
   `super().generate` and the final DataFrame from `super().predict`.
   Every generated value and all mutable model state are untouched by the
   observation. The same output is passed directly through the existing
   `load_offline_cpu_sampler` adapter.
2. On each synthetic origin/context/seed, verify that time grid and channel
   order match; independently reconstruct the native scale output from
   the captured decoder values and each channel's context mean/scale.
   Compare this with exact final native output and the adapter values.
3. Preserve raw output, normalized decoder channels, source/output pins and
   each invalid candle's index, timestamp and flags. Audit raw data before
   any optional visualization projection.
4. The opt-in **body-envelope diagnostic** raises the high or lowers the low
   only as needed to contain open and close, with no change to prices in the
   candle body, times, volume or amount. It records a separate digest. It
   rejects nonfinite fields, malformed timestamps, nonpositive prices and
   negative volume/amount; it never makes paths eligible for trading or
   simulation. The default strict forecast grid remains unchanged.

The official predictor decodes six feature channels, then inverses separate
affine scales for each and emits a DataFrame with no cross-channel envelope
constraint. Values in normalized coordinates use different origins and
scales, so comparing e.g. a normalized high to a normalized open is not an
OHLC validity test. The evidence isolates the observed defect to upstream
raw generation/inverse transform—not TradeLab column mapping. It does not
identify whether specific training, tokenizer, or sampling choices caused
the decoded feature vector to be infeasible.

A geometrically valid projection is not a calibrated wick/volatility
forecast. Neither the original raw records nor the projection should be
used to simulate stops, targets or intrabar execution. Evaluating a
jointly constrained model or forecast transform would require new,
independent market data and documented ex-ante rules.

## Measured pinned-CPU run

- 12 Stage 9 synthetic origin fixtures, both 32/96-bar contexts, three
  pinned seeds, 22-step native forecast: 72 paths and 1,584 candles.
- All 9,504 field values matched exact official native output both on
  independent inverse reconstruction and after the existing TradeLab
  adapter. Every origin's forecast timestamp grid was also checked.
- 453 malformed candles across 41 paths. Flags (overlap possible):
  high below body 362; low above body 353; high below low 25.
  At context 32, 158/792 candles and 22/36 paths were invalid; at context
  96, 295/792 candles and 19/36 paths. These are matched synthetic cases,
  not independent market samples.
- First mismatch to OHLC geometry: 32-bar context, seed 731, forecast
  step 6. Native open 52818.08984375 is below native low 52826.45703125.
  The adapter returned those same values, not a different ordering.
  Median/max positive boundary violation were 17.1328125/144.01171875
  synthetic price units. All separate projections passed geometry; no
  projection was considered a new forecast or passed to the trading grid.
- Median observed CPU call 259.160 ms; peak process RSS 407,168 KiB.
  This is a synthetic research probe and not a device benchmark.
- Timing-free content SHA-256:
  `c7008cf1ecf98fcbac8fe363a03107ba46162a47d610fcadaf199959c3cfd84f`.
  Complete measured JSON SHA-256:
  `6058332bf8f9003bfe6207cf4e730ad445c9cb90d12a9a0389097690d85b988f`.
