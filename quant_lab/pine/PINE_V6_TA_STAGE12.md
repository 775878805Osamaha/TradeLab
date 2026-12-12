# Weighted TA kernels, Stage 12

This is general per-call-site state, not a port or workaround for a named model.
The signatures are from the [Pine v6 reference](https://www.tradingview.com/pine-script-reference/v6/),
the [TradingView HMA calculation](https://www.tradingview.com/support/solutions/43000589149-hull-moving-average/)
and the [VWAP overload release note](https://www.tradingview.com/pine-script-docs/release-notes/).
The Python interfaces have an extra internal volume argument: the caller supplies
the volume of the execution context, not the parent chart's volume.

| Pine call | Python update | Local policy tested |
|---|---|---|
| `ta.vwma(source, length)` | `source, length, volume` | Independent last N nonmissing source×volume and volume windows, no result before warm-up or with zero denominator. |
| `ta.hma(source, length)` | `source, length` | WMA of WMA differences; integer half period truncated, sqrt period truncated, each clamped to 1. Local diagnostic behavior for a missing source is not native-compatible. |
| `ta.mfi(source, length)` | `source, length, volume` | Compares adjacent source values and takes the last N valid flows; a valid source following missing source feeds both sums; flat nonmissing adjacent source counts as zero flow. |
| `ta.vwap(source, anchor)` | `source, anchor, volume` | NA before first anchor or positive weight, reset before adding the anchor sample. Missing or zero-volume samples do not add weight. |
| `ta.vwap(source, anchor, stdev_mult)` | `source, anchor, volume, stdev_mult` | Same basis, volume-weighted population standard deviation, calculated incrementally. A missing multiplier gives an available basis and missing bands. |

Rollup state is deepcopy-able for rollback and independent between contexts.
Windows retain at most 10,000 observations per component. Lookback lengths are
fixed for these kernels. VWAP's source-only session overload and built-in
`ta.vwap` series are out of scope: a headless generic engine must not infer an
exchange session from UTC date transitions.

## Native acceptance remains open

The Stage 12 local results alone did not prove TradingView behavior. See the
[Stage 13 native capture and corrections](conformance/WEIGHTED_TA_RECEIPT.md).
Sparse HMA and strict VWAP-band numeric agreement remain open. The separate
[`weighted_ta_stage12.pine`](conformance/weighted_ta_stage12.pine) probe logs
plain and sparse inputs and outputs without registering alerts or placing orders.
Use BINANCE:BTCUSDT Spot, 5m, UTC. Preserve first loaded time, source SHA-256,
chart identity, settings, and raw logs; ensure a contiguous 48-bar confirmed
default capture and warm-up from at least 12 observed bars before its start.
Use source/volume from an independently captured feed for validation and check
that they agree with the native probe without replacing them. Compare each NA
mask and value before asserting parity. Change the window via Inputs if its
history is unavailable and record the new dates; do not relabel a substitute
window as the default. The original default date probe was not executed on TradingView; the date-only
Stage 13 variant was executed separately.
