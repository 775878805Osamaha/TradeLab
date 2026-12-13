# Owner-only closed-year qualification

This fixed Linux diagnostic exercises **one existing Pine and broker session**
from the approved BTCUSDT Spot one-minute year fixture, 2025 UTC. It is not
an Android transport, live strategy placement, broad script compatibility
claim or profitability test. It reads a private audited database and its
previously verified 12-month archive receipt; it never downloads, loads a
private script or exports raw bars.

The rest of TradeLab still rejects 100,001 rows per native/Preview/job request.
The fixed year is a test fixture scope on local Linux, not a changed default
budget or ability for clients to supply their own run ceilings. It is outside
the preview Android module allowlist. Pine's statement, history and graph
policies are unchanged. The existing isolated-analysis profile is enforced
with Linux address-space, CPU and wall limits, without increasing inherited
limits. Only one process and one Pine instance are used; there are no stored
checkpoints or per-bar trade logs. Reader pages are at most 256 rows.

Run with independent trusted SHA-256 values for the private closed database
and the independently verified archive receipt, not hashes inferred from
unverified inputs:

```sh
cd quant_lab
python -B -m history_engine.qualify_year \
  --db PRIVATE_DB --db-sha256 TRUSTED_DB_SHA \
  --receipt VERIFIED_ARCHIVE_RECEIPT --receipt-sha256 TRUSTED_RECEIPT_SHA
```

The existing store decoder reads through a read-only SQLite connection.
Each monthly committed row hash and upstream archive hash must match the
approved receipt. The executor checks every consumed row timestamp, rehashes
monthly and annual coverage, and verifies the exact final closed-strategy
receipt before producing one JSON summary on stdout. The file itself is pinned
again after execution. A failure or interruption never produces a success
summary; stderr can contain month/count progress. Keep the underlying records
private. Distinguish Linux parity here from future on-device qualification.
