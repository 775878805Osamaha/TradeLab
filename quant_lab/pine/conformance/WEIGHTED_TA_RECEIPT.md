# Weighted Pine TA receipt

The Stage 12 probe remains immutable. Its SHA-256 is
`c656213b21413a7349293ae0ae139ea03e627a9a45d5b4e1f3a60bbf6d9a8177`.

1. Run `weighted_ta_stage12.pine` on a regular Binance spot chart. For the
   default run, choose `BINANCE:BTCUSDT`, 5 minutes and UTC. Verify the start
   and end inputs before recording, and keep the effective chart settings.
2. Preserve TradingView's original Pine Logs CSV unchanged. If not available,
   a verbatim, complete message-only transcription is supported under a
   distinct evidence class (`transcribed`), not as original CSV. Keep the
   raw browser evidence separately. Supply messages in chronological order.
3. Independently fetch Binance spot closed klines; do not feed logged OHLCV
   back into the same comparison. Normalize them as
   `time_ms,time_close_ms,close,volume`. Use **exclusive** close
   boundaries: Binance's inclusive millisecond close time plus 1.
   Include at least 12 contiguous pre-window bars with real volume up to
   the capture end. All four indicators enter bounded local state within
   this prefix; VWAP starts only at a logged anchor. If a bounded prefix
   contains missing volume, provide the actual complete loaded origin
   instead or record that the capture cannot be admitted.
4. Create `scope.json` with `symbol`, `timeframe_minutes`,
   `first_loaded_ms`, `start_ms`, `end_ms`. Pin the first loaded bar
   from the recorded chart and confirm it is echoed by every row. End is
   exclusive. Retain the original Binance artifact and its fingerprint
   in evidence as well as the normalized CSV hash.

```sh
python quant_lab/pine_weighted_ta_receipt.py \
  --logs native.csv --mode csv --bars independent.csv --scope scope.json \
  --script quant_lab/pine/conformance/weighted_ta_stage12.pine
```

Add `--logs-sha256` and `--bars-sha256` when the artifact fingerprints
are already pinned. A valid report includes the digests, coverage, field
match counts, and first divergent timestamp, field, local value and native
value. Exit 0 means match within this scope, 1 means a scoped native value
diverged, and 2 means malformed or unproven input coverage. Expected input
samples use the printed ten-decimal format tolerance; outputs use an
absolute tolerance of 1e-8 with exact NA masks. The checker does not
authenticate provenance just because a local file has a digest.

This is historical scoped validation, not live, Replay, exchange-session,
or dynamic-length parity. Test fixtures are explicitly synthetic; they
verify the receipt contract and are not TradingView evidence.

## Stage 13 native baseline

A native Pine Logs capture on BINANCE:BTCUSDT 5m, from 2026-12-08
00:00 through 04:00 UTC (end exclusive), contains 48 confirmed bars. The
independently run native OHLCV probe supplied the normalized input
suffix (12 warm-up bars and 48 compared bars); it did not read the weighted
TA log. The reference source changes both date literals and nothing else
from the Stage 12 file. Its SHA-256 is
`2e97829fee8551eb04247470a3086c5d4e78be3566f049f9450db546d9157169`, and
the weighted TA native capture SHA-256 is
`11af7914970f6c1dcaf345376d6f1197ac8e01b02804e96ee7e2bc391ec9aeaf`.
First loaded time was 2026-11-02 00:00 UTC. Original price observations
and output rows remain outside Git.

Baseline: **331/528** values match using the declared absolute 1e-8
threshold and exact NA masks. Dense VWMA, HMA4, MFI, VWAP and the band
basis matched 48/48 each. Sparse VWMA 1/48; HMA7 0/48; sparse HMA7 0/48;
sparse MFI 2/48; VWAP upper and lower each 44/48. The first divergence
was dense HMA7 on the first bar (native 47392.1720238095 vs local
47416.37682539682). The maximum upper-band discrepancy was about 3.51e-8;
the strict comparator deliberately reports the difference.

Three diagnostic alternatives were tested separately on the same independent
input and candidate calculations each matched 48/48 for its specific column:

- Dense HMA7: the final length is 2 (truncated square root of 7), with
  half-length 3. Half-length 4 or final length 3 matched no dense rows.
- Sparse VWMA: the SMA of source times volume and the volume SMA each have
  separate non-NA windows; the denominator advances on a missing source
  bar with available volume.
- Sparse MFI: evaluate both published flow conditions separately. A present
  source following a missing source makes neither comparison true, so the
  valid product feeds both sums on that bar. Skip a missing flow product.

Simple HMA window alternatives did not establish sparse HMA parity. No
session VWAP, realtime, replay, lengths other than 4/7 HMA or 5 VWMA/MFI,
missing exchange volume, or flat native MFI cases were verified by this
window. These data are historical compatibility evidence only.

Applied the three independently checked rules to the general kernels and
re-ran the same receipt with unchanged tolerances: **473/528** matched
(+142). Sparse VWMA, dense HMA7, and sparse MFI each now match 48/48.
First remaining divergence is sparse HMA at 00:05 UTC: the native value
is NA while the local kernel reports the previous HMA value. Sparse HMA
has 47 divergent values and the two VWAP bands four apiece. These columns
are not parity-proven; this does not affect dense HMA or the VWAP basis.
