# Pine v6 conformance evidence contract

This is a generic probe, not a CantoLab or strategy implementation. It does not
check returns or published/backfilled signal integrity. Its generated manifest
lists expectations from code, **not observed TradingView results**.

## Native requirements

In a signed-in **private** TradingView chart, open Pine Editor in a scratch
layout and paste `pine_conformance_native.pine` in an unsaved new draft.
Select standard candles, BINANCE:BTCUSDT Spot, 5m, UTC. Choose Add to chart and
record the precise compiler result before inspecting values. No need to publish.
Open Pine Logs from the editor's More menu. Collect all eight OMXCONF1 rows
including index zero. On historical bars the outer Pine Logs timestamp is the
bar's **open**, not its close. Copy the raw Date,Message CSV as returned, or
record extraction method without inventing an outer timestamp. Record script
SHA, chart/exchange/timeframe, settings and exact actual first candle timestamp.
Local evaluation should use the same first eight timestamps and OHLC/volume
rows with the same timezones and source metadata; the arithmetic is intentionally
independent of those prices. Compare six Plot/data fields exactly against logged
values, treating first prior as missing. If the local syntax does not compile,
report a parser gap even if a simplified equivalent computes expected outputs.

For an **intrabar** conformance claim, run the second probe on an active chart,
preferably 1m UTC for a short capture, with no reload or replay jumps. Start
recording before the first complete live open; retain a new update, at least one
later update and the confirming update, then the next complete bar. A Bar Replay
step or a history log with one update cannot distinguish rollback from
`varip` persistence. Don't claim internal tick price parity from two feeds:
this probe is deliberately price independent, but the local replay must apply
the same sequence of opening/intermediate/closing flags for a valid comparison.
Do not infer per-tick history from a final screenshot or TradingView historical
export. Use the manifest columns and keep this outcome separate from history.

## Original-model collection prerequisites

Forever [pinned source](https://github.com/cantolab/forever-model/blob/5a4121170f4cc09512728acc3eb1e120b101eff9/foreverModel.pine)
needs private instrumented native event traces and aligned chart BTC/Symbol
peer ETH UTC data, confirmed and current HTF requested values, actual first
loaded bar, and identical settings. Its state depends on user-defined types,
mutable arrays and peer `request.security` with unoffset current high/low
and `lookahead_on`. Compare history with separately captured at-close Replay
including the first differing parent FVG/pivot state; the scalar/array probe
alone cannot prove this behavior or repair 14 missing bearish sweeps.

Fractal [pinned source](https://github.com/cantolab/open-source-fractal/blob/1bb53262deba9456f2b1a85d15c6ac5a5e880cf7/openSourceFractal.pine)
requires its own chart HTF and first-loaded receipts, C2/CISD confirmed events
and supplemental lifecycle observations, plus projection controls pinned per
run; do not pool projection-on with projection-off. Preserve the raw logs and
expected output by source version; neither model's drawing anchor is a valid
substitute for confirmation time. Native Pine compilation, semantic event
output and chart visibility are separate acceptance gates.

## Actual browser attempt

The public TradingView chart and editor loaded, and the complete historical
probe was pasted without saving. Add to chart opened a Log in modal. No auth
changes, save, publication, numeric observations or verified native compilation
were performed. The account's previous model evidence is not relabeled as a
conformance result.
