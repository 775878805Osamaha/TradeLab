# Smart scenarios · Phase 06 · offline research

Use Python 3.12 and Node 24. No account connection, Android change or order submission.
The research runner supports Binance spot BTCUSDT 3m with 15m context. Inputs are
UTC daily ZIPs from https://data.binance.vision/data/spot/daily/klines/
and their matching .CHECKSUM files, in one local folder. For each of 2025-12-01
through 2025-12-03 supply BTCUSDT 1m and 3m plus ETHUSDT 3m (SMT).
The private Pine input stays outside Git. See scenario_history.ahv10 for its exact
fingerprint. This is the December 1 research variant, distinct from the gold
acceptance source. The disabled first breakout confirmation frame is set to
15 minutes because 5m is incommensurate with 3m. The visible edge is fixed to
the first bar for display statistics. No lookahead override.

    python quant_lab/scenario_study.py ARCHIVE_DIRECTORY PRIVATE_PINE_PATH
    python -m unittest discover -s quant_lab -p 'test_smart_scenarios.py'

## Integration and sequence

1. Freeze a snapshot at each exclusive close. Label 3/5/10/12/20 subsequent bars
   in a separate pass. Start at next open. Exclude overlap within each group.
2. Reuse closed_intelligence.confluence on up to 200 admitted bars per frame.
   Require complete context and expanded volume for aligned status. Keep
   disagreement, warmup and stale evidence distinct.
3. The Apache-2.0 Chan excerpt now updates the last merged range and its
   provisional neighbour incrementally in Node. Recompute segment and center
   structure when a pen is confirmed. Publish at observation time, never on the
   pivot timestamp. The optional audit independently reconstructs each prefix
   with the original snapshot function. See chan/NOTICE.
4. Anchor the existing Pine VWAP kernel on a close leaving a previously known
   center from inside, otherwise on a prior 14-bar range break. Expose the source.
5. RVOL uses 20 preceding bars. The standalone slot callback requires a trusted
   exchange calendar and matches duration across at least five prior sessions.
   Session-mode equities are outside this continuous crypto runner.
6. Reuse Pine DMI/ADX and the existing research ATR. Track prior ATR percentage
   ranks over up to 252 observations with a minimum of 60.
7. Observe taker buy share in the first three then five closed minutes starting
   at the breakout bar. Expire after 12 bars. This is a volume proxy.
8. Both directions use prior support/resistance. Withhold a side already beyond
   its level. Entry band width 0.1 ATR, pre-trigger invalidation 0.5 ATR beyond
   the opposite boundary, stop 1 ATR from trigger and targets 1.5R/2.5R.
   These are study choices. R refers to trigger distance. Wait for a subsequent
   close, evaluate touches starting on the following bar, flag ambiguous order.
   Plans expire after 12 bars from publication. Overlapping plans are observations.
9. Compare masks on original AHV10 entries using original exits and separately
   using fixed horizons. These are conditional subsets, not new broker runs.
   Positive direction counts are gross. Deduct an illustrative 10 basis points
   per round trip. Drawdown is additive on sampled returns, not account equity.

## Standalone structural audit without private Pine

Use a new output directory outside Git for the public capture. With an admitted
CSV and manifest already present, only the second command is needed.

    python quant_lab/binance_public.py BTCUSDT 3m 2025-12-01T00:00:00Z 2025-12-04T00:00:00Z --output /tmp/spot-3m
    python quant_lab/scenario_structure_audit.py /tmp/spot-3m/klines.csv /tmp/spot-3m/manifest.json

The offline audit admits 150–2,048 consecutive BTCUSDT Spot candles starting
on a UTC quarter hour. Aggregate complete 15m buckets only. Compare every Chan
observation with the full-prefix implementation, then restart twice on shorter
inputs and require identical scenario histories, including warmup slots.
Freeze the feature digest before labelling plans. Each plan is grouped by
whether it followed, opposed or lacked a confirmed segment at publication.
Keep incomplete outcomes pending and retain any ambiguous intrabar events.
This path has no one-minute flow, strategy fills or account return estimate.

The public Binance Spot connector returned 1,440 candles for the same three
development days. The 12-column millisecond CSV with LF endings had SHA-256
`35f08cfdb26c40d9a757947200f3fb76af7cdbcc4df2d1a3081ff0d2b0284fea`.
All 1,440 incremental Chan observations matched the pre-change output and
the reference. Replaying 720 and 1,436 candles reproduced every scenario slot
through each cutoff. An active center was visible on 1,003 bars. All 212
anchors used range breaks. None met the center breakout rule. The 2,612
overlapping reference plans included 17 pending outcomes.

## Evidence and limits

Local checks on the three dates included 1,440 bars. Replaying the first two
days reproduced all 960 snapshot slots including warmup and 41 fill events.
The CLI rejects a prefix mismatch. Mutation, stale context, price gaps, missing
volume, zero volume, synthetic center anchoring and same-bar ambiguity have
dedicated tests. All 212 historical anchor events used the range fallback.
Only the synthetic fixture forced a center breakout. The final day is a
diagnostic slice of the same sample. No independent profitability validation.
The strict conjunction admitted zero observations. Do not promote these
thresholds to strategy defaults. Further work needs unseen market windows,
independent native evidence and mobile profiling before product integration.
