# CantoLab Pine source audit

These are visual Pine Script v6 indicators, not `strategy()` scripts or execution benchmarks. No upstream source was copied or modified. Research analogues are independent hypotheses, not Pine ports or evidence of profitability. “ICT/SMC” is a conceptual family, not a precise implementation contract.

## Pinned sources and licensing

- Forever Model: [repository revision 5a41211](https://github.com/cantolab/forever-model/tree/5a4121170f4cc09512728acc3eb1e120b101eff9). [README declares MIT](https://github.com/cantolab/forever-model/blob/5a4121170f4cc09512728acc3eb1e120b101eff9/README.md#L71-L73); no standalone LICENSE was present at that revision. The README designates `foreverModel.pine` as the primary script. Treat the additionally shipped `foreverByHDJ.pine` as a separate variant, not identical reference output. Preserve applicable notices if distributing upstream code in a future phase and confirm the variant's provenance before reuse.
- Open Source Fractal: [revision 1bb5326](https://github.com/cantolab/open-source-fractal/tree/1bb53262deba9456f2b1a85d15c6ac5a5e880cf7), [MIT LICENSE, copyright cantolab](https://github.com/cantolab/open-source-fractal/blob/1bb53262deba9456f2b1a85d15c6ac5a5e880cf7/LICENSE). Neither pinned tree contained strategy test fixtures or execution parity receipts.

## What the source actually measures

| Pattern | Forever principal script | Open Source Fractal |
|---|---|---|
| FVG | [Three closed higher-timeframe bars at the new HTF bucket](https://github.com/cantolab/forever-model/blob/5a4121170f4cc09512728acc3eb1e120b101eff9/foreverModel.pine#L1100-L1148). Bullish: newest low strictly above oldest high; bearish: newest high below oldest low. Bounds are the gap edges, with optional directional bias. Tracks interaction with the zone and closed HTF invalidation; do not use a back-anchored box as the time it became knowable. | No dedicated FVG detector in the pinned file; the C3/C4 T-Spot is a different box. |
| SMT | [Opposite signs of the two instruments' moves relative to anchored lows (bullish) or highs (bearish)](https://github.com/cantolab/forever-model/blob/5a4121170f4cc09512728acc3eb1e120b101eff9/foreverModel.pine#L854-L897), using bucket extremes, optional reciprocal mapping and optional second comparison pair. It is not a correlation estimator. | Absent; [README says SMT is missing](https://github.com/cantolab/open-source-fractal/blob/1bb53262deba9456f2b1a85d15c6ac5a5e880cf7/README.md#L7-L10). |
| Order block | [LTF pivot sweep and candidate creation](https://github.com/cantolab/forever-model/blob/5a4121170f4cc09512728acc3eb1e120b101eff9/foreverModel.pine#L637-L672): most extreme hit in longest eligible structural tier; a sweep candle needs nonzero range, body at least 50% of range, and opposite candle direction. The candidate level is its open. [Confirmation](https://github.com/cantolab/forever-model/blob/5a4121170f4cc09512728acc3eb1e120b101eff9/foreverModel.pine#L708-L737) uses a prior LTF close strictly beyond that open and a winning prior SMT anchor; subsequently tracks entry/target touches, not fills. | No dedicated order-block state mapped in the pinned script. |
| Liquidity sweep | [LTF wick strictly pierces a tracked structural pivot](https://github.com/cantolab/forever-model/blob/5a4121170f4cc09512728acc3eb1e120b101eff9/foreverModel.pine#L637-L672) to seed the OB logic. [ERL target hit](https://github.com/cantolab/forever-model/blob/5a4121170f4cc09512728acc3eb1e120b101eff9/foreverModel.pine#L822-L834) is tracked separately and is not a C2 rejection rule. | [C2 sweeps the previous HTF low/high and closes strictly back through the swept price](https://github.com/cantolab/open-source-fractal/blob/1bb53262deba9456f2b1a85d15c6ac5a5e880cf7/openSourceFractal.pine#L474-L480). The main C2 uses the previous child-bar's condition at the HTF rollover; optional early CISD uses an intraperiod sweep. |
| CISD | No dedicated named CISD state. Do not relabel OB confirmation as a verified CISD port. | [Tracks a level around the LTF swing extreme](https://github.com/cantolab/open-source-fractal/blob/1bb53262deba9456f2b1a85d15c6ac5a5e880cf7/openSourceFractal.pine#L700-L777), normally the open of an opposite-direction candle selected by immediate reversal/context or bounded search/refinement, with a fallback to an extreme/open. [Previous LTF close](https://github.com/cantolab/open-source-fractal/blob/1bb53262deba9456f2b1a85d15c6ac5a5e880cf7/openSourceFractal.pine#L649-L657) must break that level. Early reclaims and phase-gated confirmations are different events. |

## Availability and parity hazards

- [Forever HTF requests](https://github.com/cantolab/forever-model/blob/5a4121170f4cc09512728acc3eb1e120b101eff9/foreverModel.pine#L1012-L1037) use `lookahead_on`. The FVG tuple uses lagged OHLC, but current peer highs/lows used by SMT do not; same-clock historical versus live SMT equivalence is therefore **not** assumed. Its [HTF pivot functions](https://github.com/cantolab/forever-model/blob/5a4121170f4cc09512728acc3eb1e120b101eff9/foreverModel.pine#L236-L248) need one bar on the right and are requested without shifting the pivot output. Do not publish them at the pivot bar or before the confirming HTF candle closes. A further [preview request in the HDJ variant](https://github.com/cantolab/forever-model/blob/5a4121170f4cc09512728acc3eb1e120b101eff9/foreverByHDJ.pine#L2180-L2188) also fetches unshifted current HTF OHLC with lookahead enabled.
- [Fractal current HTF OHLC is unshifted with lookahead enabled](https://github.com/cantolab/open-source-fractal/blob/1bb53262deba9456f2b1a85d15c6ac5a5e880cf7/openSourceFractal.pine#L474-L480). The [main C2 branch waits for rollover](https://github.com/cantolab/open-source-fractal/blob/1bb53262deba9456f2b1a85d15c6ac5a5e880cf7/openSourceFractal.pine#L816-L830); do not infer that every interim variable is a causal entry. Visuals can be [back-anchored on reveal](https://github.com/cantolab/open-source-fractal/blob/1bb53262deba9456f2b1a85d15c6ac5a5e880cf7/openSourceFractal.pine#L490-L517) or [deleted after C4 invalidation](https://github.com/cantolab/open-source-fractal/blob/1bb53262deba9456f2b1a85d15c6ac5a5e880cf7/openSourceFractal.pine#L616-L636). A final screenshot is not the historical event stream.
- Backtesting guard: retain origin, availability/confirmation and invalidation times separately; merge intermarket observations only on aligned, completed UTC bars; never forward-fill peer gaps. Enforce right-confirmed pivots and closed HTF buckets, and do not rewrite previously recorded signals when invalidations arrive. Test prefix invariance and causal order separately from eventual Pine parity. Native Pine parity still needs point-in-time TradingView fixtures and per-event diffs.

## Explicit comparison gate

No TradingView event export for either pinned CantoLab revision is in the
checkout; the pre-existing TradeLab/price fixtures are not CantoLab references.
The independent research analogue cannot be used as a same-strategy candidate.

`ict_pine_parity.py` compares normalized `tradelab.ict-pine-events.v1` JSON
traces on the original Pine indicators' **closed-chart-candle** confirmation
grid. It does not compare provisional intrabar states. The source has to be
TradingView; obtain an independently reviewed export and record its exact
SHA-256 separately from the JSON. The reviewer must confirm origin, pinned
source/instrumentation fidelity, exchange-qualified symbol, session and UTC bar
grid, input datasets (including any SMT peers and HTF aggregations), exact
settings, and all candles including eventless intervals. Provenance labels
and SHA-256 equality alone do not authenticate the source or prove completeness.

For each trace provide `schema`, `origin`, `model` (`forever` or `fractal`),
`script_commit`, `script`, `symbol`, `timeframe`, `settings_sha256`,
`inputs_sha256`, `features` (canonical subset ordered as `PINS`), and
`candles`. Each candle has ISO 8601 timezone-aware `open`, `close`, and
`events` (empty list if none). Each event has `feature`, `direction`
(`bullish` or `bearish`), `confirmed_at` (equal to that candle's close),
`anchor_at` (not necessarily the confirmation timestamp), and positive
decimal `low`/`high` (equal for a price level). The exact setting and input
receipts should accompany the trace. Use origins `tradingview_pine_export`
and `tradelab_pine_port`, respectively. Do not change the upstream checked-in
scripts; prepare separate trace instrumentation for the export and audit its
semantics against the originals.

```sh
python quant_lab/ict_pine_parity.py tradingview.json candidate.json \
  --reviewed-reference-sha256 <externally-reviewed-sha256>
```

The comparison fails on a missing candle (even if eventless), differing
confirmation/anchor/price bounds, different pinned scope, or mismatched
reviewed bytes. An all-empty comparison or a comparison without positive
observations of every claimed feature is insufficient. A passing result is
only agreement in the supplied scope and observed directions; it does not
establish trade execution, profitability, source coverage, or platform parity.

See the [Arabic TradingView export guide](ICT_EXPORT_GUIDE_AR.md) for the
requested pinned scope and observer protocol. `ict_pine_logs_import.py` checks
the complete baseline interval against a UTC Binance Spot candle grid and
normalizes Pine Logs CSV into this comparison format; successful import alone
does not verify instrumentation fidelity or establish parity.
