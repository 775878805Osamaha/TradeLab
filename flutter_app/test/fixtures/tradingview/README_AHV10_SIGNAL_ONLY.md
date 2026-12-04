# AHV10 owner signal-only capture (2026-12-04)

Original file: `pine-logs-AHV10.csv` (62,525 bytes), preserved byte-for-byte.
SHA-256: `7f22e284d3aa7009bb81997ecccc769d36e0a1878ed0a06bd17a656739054428`.
219 records, each 27 data fields after the V1 prefix; 137 BUY and 82 SELL, no non-signal rows. UTC bounds 2025-01-03 08:00 to 2026-11-25 00:00. Not a continuous candle reference, not a full replay source, not candle-by-candle parity.

Acceptance: use original V2 OHLCV (SHA-256 `6a052a535dc4bf77d3687a10446e9572bdf523a3bc80e2fe728a2c290899da7f`) from 2026-01-01 23:00 UTC. Existing V2 policy excludes the last unconfirmed row, leaving 5,334 candles. TLSEC1 supplies only session/external context. All 85 overlapping signal timestamps exist in V2 with identical OHLC; all 219 captured targets satisfy close +/- 50. The owner reports 84 matches from an independent default V10 calculation; this is not a measured Dart general-runtime result.

Owner-authorized single warm-up exception: 2026-01-02 04:00 UTC, epoch ms 1767326400000 (first overlapping signal). Do not compare that timestamp on either side; do not trim further bars. Evaluate the complete confirmed V2 input and compare signal presence/absence, direction, exact UTC timestamp, stopLevel absolute tolerance 0.001 and targetLine = close +/- 50 (floating arithmetic tolerance 1e-9) through the last recorded signal, 2026-11-25 00:00 UTC. No absence assertion after the last captured signal because the capture ends there. Treat completeness of the signal list within that window as the owner's acceptance hypothesis, not an independently verified guarantee. Audit-only plots are inserted in memory at the unique final pre-broker anchor; source SHA is asserted. On rejection, the successfully returned prefix and any observed raw values on the rejected candle are reported separately. The rejected candle is never considered completed or accepted, and the original broker exception is rethrown. No additional warm-up exclusion is authorized. Broker Properties are provisional test settings, not verified owner settings.

Keep default fractional exit rejection (`verifiedFractionalExitCrossing: false`); the known expected blocker is candle 32 / index 31, `broker_exit_tick`. The acceptance test must fail on a real runtime exception; no expected-error conversion, skip, tolerance inflation, or guessed stop rounding. The existing separate TLBROKER1 opt-in test is not enabled in this acceptance test and is not changed. The 25M finite instruction ceiling is audit-only, same as the existing capability probe.

No comparison of `closedtrades` or trade ledger. Owner reports jumps of two after SELL signals on 2026-01-15 02:00, 2026-06-23 08:00, 2026-07-07 23:00, 2026-07-10 09:00, 2026-07-31 03:00, 2026-10-22 01:00 and 2026-11-18 20:00. Cause unknown; await original List of Trades and its timezone/units, including stop exit fills, before deciding AHV10 stop-price rule. Do not infer it from requested prices or these counts.

Run from flutter_app:
`flutter test test/pine_ahv10_signal_acceptance_test.dart --reporter expanded`

No original ahv10.pine edits, main merge or production deployment.
