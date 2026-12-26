# Local research Trade Ticket v1

A ticket is an immutable owner-local audit of a **blocked research decision**,
not a recommendation, signal, order, paper broker request, approval, or risk
override. It does not run models or providers and makes no network requests.

- Requires exact independently retained backtest and Risk Officer receipt hashes.
  Both must already exist under the same frozen development experiment.
- Requires a completed Pine strategy backtest and matching registry draft revision,
  lineage and source digest. Records only historical evidence and a verified review;
  no source code, account ID, API key, or filesystem path is emitted.
- Historical evidence is never treated as a current quote or actionable proposal.
  Without qualified current-market and proposal inputs, the snapshot and proposal
  are null; side, entry, stop, target, quantity and execution costs are unknown.
  Risk approval and paper/live execution authority are always false.
- Uses the existing owner-local SQLite database and immutable content store. One
  ticket per experiment; replaying the record request does not change the ticket or
  extend its fifteen-minute research window. Exactly at expiry it remains readable
  for audit and is labeled expired. A clock earlier than issuance fails closed.
- Reopening uses an existing database read-only, checks a receipt SHA retained by
  the caller, and reconstructs the whole body from the linked evidence. A local
  checksum alone is not source authenticity. The caller must retain the original
  pin separately; no claim of protection against replacement of all trusted anchors.

```sh
python quant_lab/research_trade_ticket.py --root /owner/existing-lab \
  record EXPERIMENT_SHA --backtest-sha256 BACKTEST_SHA --risk-sha256 RISK_SHA
python quant_lab/research_trade_ticket.py --root /owner/existing-lab \
  read EXPERIMENT_SHA --expected-sha256 TICKET_SHA
```

No native Android-specific route, paper trading pipeline, live trading, or independent validation
is added by this CLI.

## In-app inspection

Open the corresponding saved Research Risk Review, then Advanced Diagnostics &
Audit. Paste the CLI ticket and enter the expected fingerprint you retained
separately. The screen checks the exact linked experiment, risk and backtest,
revision, data, historical market, and engine identities. It recomputes the
advisory expiry from local time, not the untrusted outer freshness label. The
inspector displays only the blocked outcome and unknown fields. No ticket or pin
is saved on the device, and closing diagnostics discards the inspection.
