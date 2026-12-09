# Stage 9: permanent AHV10 acceptance and independent diagnostics

## Private AHV10 regression
The original source and three native-feed series remain unmodified. The
immutable gate validates SHA-256 for the Pine source, six native feed exports,
the 297-bar observer, the full List of Trades and official workbook. It reads
all 87 native input values and checks the pinned Strategy Properties rather
than assuming Pine defaults. The workbook's displayed session clock is
normalized to its Pine literal (e.g. 07:00–20:00 → 0700-2000).
It checks the 2025-01-01 23:00 UTC warm-up origin, the native observer window
and the original feed counts (11,298 gold 60m / 5,895 gold 120m / 11,298
silver 60m). The external margin profile remains opt-in and instrument-bound.

Both modes ran the full 11,298 chart bars: 234 ordered closes, 15 margin
fills, 15 native remainders independently inferred from later legs of the
same unpyramided entry. Local original and observer receipts had identical
234 closed legs, 453 fills and 15 margin events. The original checked 1,485
observable fields; the separate plot observer checked 2,673, both over 297
bars. The original local receipt includes pre/post-fill state for all 11,298
bars, plus the full fills, closed legs, margin receipts and pending state.
Local order state and margin values are not native-verified just because
they exist in that receipt. Concurrent diagnostic runs took 142.55 and
140.85 s respectively; these are not controlled repeated benchmarks.

The Strategy Tester workbook and its **238** closed-trade native list cover
through December 9, while the parity replay has **234** through the November
cutoff. The evaluator reconciles full native workbook vs full native List for
all/long/short net, gross gains, gross losses, profit factor and win rate with
export precision accounted for; then reports cropped native and local
metrics independently. It does not compare full-workbook maximum drawdown
against cropped equity. TradingView's close-to-close and intrabar drawdown
are separate, not aliases. Native order and equity traces on all 11,298 bars
still need a same-origin capture.

### Reproduce after a meaningful engine change
Use a private machine permitted to retain the exports (not public CI).
Six CSVs live in a warmup/ subdirectory; the three native report files
are adjacent, with filenames in ahv10_acceptance.PIN. Use openpyxl 3.1.5.
Select a receipt path outside the repository and fixture directory.

    python quant_lab/ahv10_acceptance.py --fixture-dir "$FIXTURES" --source "$AHV10_PINE" --mode original --private-output "$RECEIPTS/original.json"
    python quant_lab/ahv10_acceptance.py --fixture-dir "$FIXTURES" --source "$AHV10_PINE" --mode observer --private-output "$RECEIPTS/observer.json"
    TRADELAB_AHV10_ACCEPTANCE=1 TRADELAB_AHV10_FIXTURES="$FIXTURES" TRADELAB_AHV10_SOURCE="$AHV10_PINE" python -m unittest discover -s quant_lab -p test_ahv10_acceptance.py

CI runs public gate-negative cases; the private replay is explicitly skipped
without opt-in. Missing or modified private fixtures fail when opted in.

## Forever and MTF
The generic probe compares six request variants and records first-loaded
time, bar edges and native execution flags. Its parser rejects incomplete
candle grids. The code compiled and was added to the native BINANCE:BTCUSDT
5-minute chart with ETHUSDT as peer. TradingView's date navigation for
Nov 26–27, 2025 did not yield records; the selected probe log panel showed
“Waiting on logs”. There are no new native historical or Replay values
for this window.

In the independent local archived test, all 48 chart bars aligned for the
peer child and previous-confirmed controls; unshifted price pairs on 32
bars matched only the sealed values and 16 matched both reconstructions.
No causal attribution, engine MTF semantics change, or filter hiding the 32
extra events. Separately, the two old native Replay exports still have 14
event-different bars and one order-only bar; the first known event difference,
17:15 UTC Dec 2 at 91374.31, remains unexplained. Fractal's 63 / 105-event
historical results are prior scope only, not an expanded certificate.

## Independent results
- Reverified all seven Stage 8 native margin probes, eight fills and 216
  fields. No new cross-asset margin rules were promoted.
- [Host runtime probe](../runtime_probe/README.md): 60 process invocations,
  two runtime paths, identical paired digests; Linux only, no Android choice.
- [Kronos audit](../forecast_stage9.md): real pinned CPU inference, 120
  primary and 40 repeat paths. Strict OHLC integrity rejected 757 / 2,640
  sampled candles; close-only exploration did not repair or certify them.
  Synthetic diagnostic, not validation or permission to trade.
- [Master acceptance](MASTER_ACCEPTANCE_MATRIX.md) lists release gates
  per subsystem.

No chart, risk policy, native reference or existing AHV10 path changed.
No private Git upload, holdout, main merge, APK, paid service, live trading,
or new broad market/Quant Lab deployment or parity.
