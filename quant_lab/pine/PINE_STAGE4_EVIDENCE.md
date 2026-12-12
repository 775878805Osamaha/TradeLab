# Stage 4: Pine native comparisons and acceptance limits

## Captured evidence

- The [fixed native probe](conformance/pine_conformance_mtf_stage4.pine)
  compiled in TradingView on standard BINANCE:BTCUSDT 5m candles in UTC.
  Eight log records in the 2026-12-09 15:45–16:25 UTC window matched
  104 fields locally, including 48 ETH 1h time/close fields and 32 full/sparse
  function-counter and SMA fields. The six ETH values and associated hours
  are native observed inputs, not an independent full underlying OHLCV
  export; chart prices were irrelevant placeholders. Unoffset historical
  HTF lookahead was explicit. With the default research guard the same
  unshifted request is refused. Native rows were transcribed from the UI,
  not downloaded as CSV, and are kept privately.
- Probe source SHA-256:
  d09c0e576057baced74568e586e8f429ab99e204c087e8d9b1253c82c73aa028.
  Private transcribed receipt SHA-256:
  cee5113134f70b399a325d72b0c9ca906c796041d14317d3e651f296eb2ccb2d.
- **Fractal**: ran the unchanged checked-in Pine Logs capture over 4,608
  BTC 5m candles with the pinned hourly BTC context. Against the same-start
  native Replay reference, the 576-candle window matched all 1,152 usefully
  timed core/aux envelopes, with zero capture errors, event differences or
  ordering differences. Baseline: 63 events, including 17 C2 sweeps, 18
  Early CISD, 14 confirmed CISD, 5 C2 invalidations, and 9 C4 invalidations.
  The independent projections-on capture matched 105 events; the extra 42
  consist of 14 recorded values for each of the three targets. Direction,
  anchoring, confirmation, levels and event ordering were compared. This
  does not certify drawing geometry or native intrabar behavior.
- **Forever**: source parses and the closed-input comparison can begin
  executing its original program. With the normal 10,000-statement ceiling
  the archived run stopped at source 343:13 after 2,796 closed candles,
  before the 576-candle window. This is not a divergent event. A larger
  bounded diagnostic budget can be selected without changing the original
  program or default execution rules. The previous 14 native differences
  are not explained by this diagnostic.
- **AHV10**: recovered the exact [original audit fixture](https://github.com/775878805Osamaha/TradeLab/blob/53ad77197b8c0279d1b58d68da00af57b5478b6a/flutter_app/test/fixtures/pine/ahv10.pine).
  SHA-256 c56228d7c374848392823d0ab7be18fae31c64871b734f5cb576d75d06e504c7
  and Git blob efd3b24b629fbfa5baf0a22b01af9a4ba078ace1 were verified. Raw
  Library variants differ and are not substituted. The audit source still
  stops at ta.dmi (line 143); no strategy trades or actual account fills
  have been compared. Existing AHV10 engine and fixtures untouched.

To rerun, supply the two private ZIPs previously delivered and invoke
python quant_lab/pine_model_audit.py BASELINE.zip SUPPLEMENT.zip Fractal.
Repeat with --projections or with the model argument Forever and an
explicit --statement-budget if needed. The CLI emits counts and a first
event-difference discriminator, not raw market values.

## Kronos CPU smoke

The official Kronos-mini source at 67b630e67f6a18c9e9be918d9b4337c960db1e9a
and pinned Mini/Tokenizer-2k weights ran in a capability-dropped chroot with
no network egress or host workspace mounted. On one CPU thread with
PyTorch 2.10.0+cpu, warm medians were 221.355 ms (128→8) and 2,374.412 ms
(512→24); startup 7.151 seconds, peak RSS 397,764 KiB. Four repeats with
the same fixed seed per scenario produced identical digests; 128 synthetic
forecast rows passed finite/UTC grid/OHLCV checks. This is not trading
performance, an independently dated sample, or execution of the 550-cell
forecast experiment. Training cutoff still unverified.

## Profiling

The pre-change hotspot on the UDT + scalar-array + EMA smoke was recursive
snapshot copying. Scalar-array snapshots now copy the container directly;
reference arrays still use memoized deep copies, and TA state is cloned per
executed site rather than cloning all call state each bar. In paired 5,000
bar profiles, cumulative deepcopy time fell from 0.855 to 0.524 seconds;
profile total fell from 1.791 to 1.397 seconds. AST evaluation and snapshot
copying remain major CPU shares. Wall-time measurements and RSS/tracemalloc
receipts vary by workload and are not Android measurements.
