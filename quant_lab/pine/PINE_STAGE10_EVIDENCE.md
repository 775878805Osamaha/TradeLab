# Stage 10: independent native and isolated runtime evidence

## AHV10: December extension without replacing the original
TradingView Pine Logs exported a distinct Nov 27–Dec 9 capture anchored
to the same Jan 1, 2025 23:00 UTC origin and native absolute index 11,278.
Exact overlap was 20 gold 60m, 11 gold 120m and 20 silver 60m bars; no
difference in source timestamps, including short bars, or OHLCV. The join
keeps the original bars and appends 183, 95 and 183 respectively. It refuses
revised overlaps, changed symbol metadata or origin, missing overlap, and
changed bytes. Native CSVs are private; their hashes are pinned in code.

The extended unchanged source replay used the original 87 inputs over
11,481 / 5,990 / 11,481 bars and retained the first 234 closes. It matched
**238 / 238** original List of Trades closes through the Strategy Tester
cutoff on Dec 9, including fill timestamps, sides, IDs, exact prices and
sizes, commission and profit to native report precision; **461 local fills**,
15 margin events. The new local receipt has 11,481 pre/post state snapshots.
The independent Stage 9 private original and observer were rerun: all 234
closes, 453 fills, 15 liquidations/remainders, and 2,673 observer fields
still matched (1,485 original-source fields in the same 297-bar window).
No Pine execution-engine semantics were changed.

| Scope | Closed rows | Net P&L | Gross profit | Gross loss | Profit factor | Win rate |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Full cutoff, all | 238 | 2,006.47 | 10,780.00 | 8,773.53 | 1.229 | 30.67% |
| Full cutoff, long | 140 | 1,396.07 | 6,855.00 | 5,458.93 | 1.256 | 32.14% |
| Full cutoff, short | 98 | 610.40 | 3,925.00 | 3,314.60 | 1.184 | 28.57% |

These are report display values matched by the extended local close ledger,
not investment estimates. Average local closed leg: 8.43054 (native net
divided by 238, not an independent field). Local snapshotted end-of-bar
equity peak-to-trough is 1,829.00230; the official report separately lists
1,779.21 close-to-close and 1,836.00 intrabar. These remain **uncertified**
as equivalent definitions. No complete native equity curve or full-window
internal state was captured. Local snapshots and the 297-bar native window
must not be substituted for that missing evidence.

Replay with the private fixtures from Stage 9 plus the separate December
directory, not a public workspace:

    python quant_lab/ahv10_native_extension.py --fixtures "$PINNED" --extension "$DECEMBER" --source "$AHV10_PINE" --private-output "$RECEIPTS/extended.json"

Original/observer/extension took 146.86/143.80/147.26 seconds in the
multi-task host session. These are timed replays, not an improvement
benchmark or controlled latency percentiles.

## Forever: two new native observation modes, a narrower next hypothesis
A separate recent historical request probe covered BTCUSDT 5m → ETHUSDT
60m (Dec 9, 2026 14:00–18:00 UTC). It matched all **288/288** tuples,
including **88 missing-value masks**, versus TradeLab with separate
market-only exports and independent child-to-parent aggregation. 34 of
48 unoffset ETH high/low requests matched only sealed data; 14 matched
both candidate series. This is stateless, with different loaded history
lengths; it is not a full model parity test.

The official [first available day control](https://www.tradingview.com/support/solutions/43000692816-how-much-data-is-available-for-bar-replay/)
reported June 22, 2024 for the tested BTC 5m session. Native Replay was
started from the official date picker on Nov 26, 2025, no purchase. Across
the complete 14:00–18:00 UTC grid, the standalone probe captured 104
updates: 48 confirmed and 56 unconfirmed. All 624 ETH request tuples
were missing, across all six variants including same-timeframe and prior
hour. The probe used explicit plain BINANCE:ETHUSDT while the chart
reported a replay-qualified BTC identity. No session identifier is in
Git; the integrity-checked redacted receipt retains the native SHA.

This is a new Replay coverage difference and a testable candidate for the
SMT investigation, **not** proof that the original Forever execution
made these identical calls with an identical context, or the cause of
its 32 local extras or the 14 native-to-native diffs. Before changing
the engine, repeat exact-state Forever with contemporaneous anchors,
and compare self-requests, a second Replay chart and explicit peer
resolution under pinned settings. No forced NA behavior or event filter.
Fractal received a strict drawing-lifecycle comparator; independent
native Fractal asset/bias/realtime windows are still outstanding.

## Isolated independent tracks
- [Kronos geometry trace](../forecast_stage10.md): 72 actual pinned CPU
  predictions, 9,504 channel values equal at the official output and adapter.
  The official output already violated OHLC geometry for 453/1,584
  synthetic candles in 41 paths. The separate display-only projection
  preserves raw values and cannot unlock simulation. No holdout or market
  result was used.
- [Engine comparisons](../OFFLINE_ENGINE_COMPARISON_STAGE10.md):
  Backtesting.py matched 10/10 scoped cases; Nautilus matched the public
  BTC spot sample and retained the genuine synthetic low-volume divergence
  (four fills vs two). No production dependencies or external orders.
- [Native-runtime probe](../runtime_probe/README.md): compiled host C FFI
  with cancellation and error recovery. Ten runtime-probe tests passed.
  No Dart runtime proof, Android on-device result, APK or app edits.

## Next acceptance gates by dependency
1. Native Replay request/context A/B and same-origin original Forever
   anchor/state comparisons before engine policy. Then independent
   Fractal market, bias, drawing and realtime windows.
2. Same-origin native AHV10 full-bar evaluation and account-state capture;
   separately prove close-to-close and intrabar drawdown semantics.
3. Cross-asset native margin / order fingerprints before generalizing
   execution. Run the private 234-row gate on every material engine edit.
4. Freeze a valid Kronos setup before any independent evaluation. Reject
   invalid paths for trading, including when a display projection exists.
5. Evidence from Android tooling/devices (an APK requires approval), the
   remaining isolated engines, agent/workflow and market-connectivity
   fault tests. No holdout, release or production switch.
