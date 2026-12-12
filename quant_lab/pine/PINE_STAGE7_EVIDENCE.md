# Pine v6 Stage 7: strategy evidence and causal feed audit

Diagnostic only. No production chart, AHV10 source, data-provider policy,
paper/live routing, risk settings, or final holdout changed.

## AHV10 and native capture eligibility

- The pinned, unchanged source has SHA-256
  `c56228d7c374848392823d0ab7be18fae31c64871b734f5cb576d75d06e504c7`.
  Do not treat a similarly named saved TradingView script as the same version.
- Added opt-in immutable broker receipts with separate script-evaluation and
  post-close-fill snapshots, position, realized/unrealized P&L, equity, new
  closed records, new fills with submission/fill bar and side, and pending
  orders. After an on-close market fill, the same bar's strategy evaluation
  cannot see that fill; the next evaluation can. A failing step cannot advance
  either receipt cursor. The receipt provides an exit order ID and, separately,
  the local matcher's action; a native export of an ID alone is not evidence
  for the same branch of a stop/target bracket. This adds no new fill rules.
- The unchanged 297-bar private local diagnostic completed both effective
  60m and 120m confirmation-input runs: 5 closed and one open, with 832
  records per run across both observation phases. The serialized **local**
  broker tapes were identical (SHA-256
  `0d4a8a16e391050ab9ac1d6232c3f7c3492252975265d6151237bbff6c5ef015`).
  This is not evidence that the user's TradingView settings used one value
  or the other. No native-trade parity claim.
- TradingView compiled this exact source and exported the original List of
  Trades. Private native export SHA-256:
  `f4242a1c1bee360cc5845a1214a13faa4a55e5cccc6e15d378ccf46c01b35913`.
  The report starts in January 2025 and shows 238 closed legs. Its settings
  specify 10,000 USD, 100% of equity, no pyramiding, zero commission/slippage,
  1x long and short leverage, standard four-tick granularity and evaluation
  on close. The 60m confirmation input is selected, confirmation filter off.
- Seven native closing legs fall in the 297-bar window, versus five local
  closes with cold state. First native-only entry is Jan 2 at 04:00 UTC
  (closed Jan 2 at 15:00); the first local entry is Jan 5 at 07:00 UTC.
  For the five shared entry positions, the entry price and the non-margin
  exit price/time match in the baseline descriptive join. Native position
  sizes differ, and one native short produced a separate Jan 15 margin-call
  leg. Do not treat this descriptive join as a comparable-state backtest.
- The report's 238 legs group into 223 completed entry positions. Quantizing
  100% of reconstructed pre-entry equity by the observed 0.1-quantity grid
  yields all 223 sizes with no ambiguous case under worst-case cumulative
  displayed cents rounding. The new opt-in offline profile can reproduce
  that arithmetic for flat, same-currency, on-close entries with zero
  commission/slippage, while keeping the historical fixed-unit default.
  It does not model opening margin checks, forced liquidation, delayed
  percentage sizing, or cross-currency conversion.
- A separate append-only, pinned-prefix native Pine observer produced 297
  evaluation bars, seven new closed events and 121 open-state records.
  All 297 bar edges and close prices match the separately captured gold
  input. Observer export SHA-256:
  `471c324804f0ff303642509a342f6e9a0bed4bc23cb1994d405dc7f53c6e8680`.
  The first observation was at native bar index 5,913 with 142 prior closes;
  the actual native state origin is 2025-01-01 23:00 UTC. The cold local
  run starts 2026-01-01 23:00 UTC; equity and raw stop already differ
  on that very first observation. Of 594 directional buy/sell flags, 593
  matched; the one remaining buy differs Jan 2 04:00 UTC. The size, wealth,
  and stop thresholds therefore are not accepted as same-context parity.
- Native `syminfo.mincontract` is 0.1 and all 297 independently logged
  `strategy.default_entry_qty(close)` values match the quantity function
  at 1e-8 absolute with the native equity, price and point value. A cold
  local run with the sizing profile ended with a 2.0-unit open position;
  native is 2.5. Sizing arithmetic is independently verified here; margin
  calls and restored warm-up are separate issues.
- The comparison gate rejects mismatched script hashes, effective inputs,
  strategy properties, history origin, execution phase, native-feed identities,
  and missing coverage. It uses an independent expected candle-open timeline
  and a known prior closed-trade counter, requires rows even with no signal,
  and rejects missing same-bar trade events, gaps in their ordinals or a
  wrong open-state count. Compared fields can still be a bounded projection,
  not complete fill/replay/broker parity.
- The existing TV6CTX log format now has byte hashing, strict row validation,
  independent optional timeline validation and adjacent-window stitching. It
  preserves short bars and authentic gaps, retains requested bars that start
  before their capture window, and rejects duplicate, overlapping, truncated
  or mixed-source captures. Actual Stage 6 files re-import as 297 gold 60m,
  155 native requested gold 120m, and 297 silver 60m. This does not fill the
  missing full-period 120m or silver session archive.

## Forever

Downloaded 4,608 contiguous Binance Spot ETHUSDT 5m bars for 2025-11-17
00:00 UTC inclusive to 2025-12-03 00:00 UTC exclusive. Closed children
aggregated to 384 hours with zero differences across 1,536 OHLC fields
versus separately downloaded Binance 60m. The same 384 native archived
TradingView hourly rows matched as well. Exact-decimal closed-child prefixes
and sealed-hour totals are separate data products; no reconstruction is
inserted into the runtime or treated as native replay evidence.

All eight sampled unshifted local ETH high/low reads at the three anchor
hours and comparison start matched **sealed** hourly extrema; five differed
from values available after the corresponding first 5-minute close. Those
five extrema first became observable on 26 Nov at 15:30, 16:40, 17:50 and
17:20 UTC, and on 1 Dec at 01:00 UTC respectively. This isolates a real phase
difference in the local diagnostic; it does **not** prove which values
TradingView Replay consumed, why any particular SMT/order-block event differs,
or why 14 native runs diverge. None of the 32 additional local events is
suppressed or reclassified. Fractal's existing one-window evidence is unchanged; no new native window is certified.

## Performance and forecast research

- Narrow graph traversal change: skip scalar work-list entries, retain exact
  identity, order, resource ceilings and rollback behavior. The same
  305 warm-up states were evaluated against both implementations with
  matching graph identities; 131 nonempty states, up to 2,923 references.
  Isolated median 1.291 to 0.652 ms and p95 4.948 to 2.756 ms.
  One full archived A/B run kept the 576-row Forever output SHA identical
  (`10f546fa76176412556e99209dce5cbef7a18cdc66823bfc95e79638d9baf82c`),
  including the same 32 differences. Wall time 230.692 to 225.621 s from
  a single non-controlled pair is descriptive, not a demonstrated overall
  speedup; the AST and UDT snapshots remain dominant. Both archived Fractal
  outputs (63/105 events) were identical. No Android responsiveness claim.
- Kronos grid adapter freezes model/config/tokenizer/artifact identities and
  passes only an immutable contiguous OHLCVA prefix to the sampler. One
  22-step path per origin/seed is reused for all 25 thresholds, rather than
  re-running the model per cell. Unit evidence uses a seeded controlled
  sampler. No holdout read or out-of-sample performance claim. Loading of
  audited pinned classes in a dedicated offline process is a caller precondition.
  The exact publisher weight artifacts were downloaded and hash checked
  separately. A real Stage 7 checkpoint run did not complete because the
  CPU PyTorch wheel fetch timed out; only the controlled sampler exercised
  the new grid.

References: [TradingView broker emulator](https://www.tradingview.com/pine-script-docs/concepts/strategies/#broker-emulator),
[requested context and gaps](https://www.tradingview.com/pine-script-docs/concepts/other-timeframes-and-data/).
Raw proprietary scripts, market rows, broker tapes and settings are not
distributed in Git. See [Stage 6](PINE_STAGE6_EVIDENCE.md) for earlier evidence.

## Follow-up: matching the actual native history origin

- The unchanged TradingView report workbook exports the Performance, Trades,
  and Properties tables. All 87 effective input values in Properties match
  the pinned source defaults after decoding UI booleans and session strings.
  A signed-In native report is an observation of these settings, not a claim
  that arbitrary persisted user layouts currently have the same settings.
  Workbook SHA-256:
  `32849de03bfd329818e1c899399174a77f77e8b0d5455b98720a24f586f7bc5c`.
- Two bounded windows with the same native origin 2025-01-01 23:00 UTC
  and consecutive physical chart indices (0 then 2,915) reconstructed
  6,210 TVC:GOLD hourly bars, 3,240 authentically requested 120m gold
  bars, and 6,210 directly exported OANDA:XAGUSD hourly bars through
  2026-01-20 22:00 UTC exclusive. Of the 6,208 shared opening timestamps,
  nine end times differ. No reinitialization, cross-provider substitution,
  gap filling or extension of short session bars. The bounded window source
  and a deterministic one-line batch selection are documented in
  [stage7_context_with_origin.pine](conformance/stage7_context_with_origin.pine).
- The warmed trade comparison matches the first 14 closed trades exactly
  on entry/exit timestamps, side, prices and quantity. The first mismatch is
  native trade #15: a partial liquidation of a short at the observed high
  on Feb 18, 2025 03:00 UTC; the local emulator does not liquidate and exits
  the full 3.5 at the later protective stop. This is a different finding
  from the cold-start Jan 2026 first mismatch.
- In a standalone native control (no AHV10 edits), the Jan 15, 2026
  liquidation also occurred at the observed bar high, not the earlier
  calculated liquidation threshold. It closed 1.0 of 2.6 short units,
  leaving 1.6 for the later protective exit. Do not generalize the minimum
  liquidation quantity from these observations or enable live routing.
  Private probe SHA-256:
  `a27d38c37b24d98b53e1f366bbac2043c7289f96223b0784f3709b62d40a3adc`.

- Extended direct captures through the previous Nov 27, 2026 horizon:
  11,298 gold hourly, 5,895 gold 120m, and 11,298 directly observed silver
  hourly rows. On the final shared open gold closes at 19:45 UTC and the
  silver candle closes at 20:00 UTC, kept unchanged. Of 11,296 shared
  openings, 14 actual closes differ between symbols. Capture bounds filter
  bar opens, not candle widths; validation still preserves physical close.
- Fresh November market observations are a separate snapshot, not an
  in-place replacement for TLSEC1. All previously archived timestamps
  overlap. Gold 60m differs in 173 fields (170 volume, one each open/high/
  close); requested gold 120m in 90 fields; silver in nine volume fields.
  First hourly gold change is Nov 18 2026 volume; first price change Nov 20
  01:00 UTC. Keep older AHV10 tapes independently provenance-qualified.
- The warmed candidate previously stopped after 5,081 bars on Nov 10, 2025.
  In that example the binary float expression 4085.22 + 50 is one ULP
  below the valid 4135.220 grid target, while the corresponding official
  trade list records the actual target fill at 4135.22. Added an explicit
  non-marketable bracket-limit input cleanup only for float values within
  one ULP AND one millionth of the instrument tick. The raw requested value
  is retained. A genuinely fractional or decimal-typed off-tick value,
  delayed order, nonzero commission/slippage profile and market data
  remain strict. This is not a new general limit or fractional order rule.
- With that option the pinned, unchanged AHV10 source completed all 6,210
  warmed bars and the 297-bar observation window, with 140 local closed legs
  versus 149 native, and a 2.5-unit open position in each. Native equity
  remains different owing to earlier execution differences starting at
  trade #15; a matching final position does not certify broker parity.
  Warmed run: 75.14 seconds and 72,380 KiB peak RSS in one cloud Python run,
  not an Android benchmark or repeated latency distribution.

See [future Android evaluation contract](PINE_ANDROID_EVALUATION_CONTRACT.md)
for a proposed interface and acceptance targets, not a runtime choice.
