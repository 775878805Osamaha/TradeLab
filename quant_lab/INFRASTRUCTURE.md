# Quant Lab infrastructure: verified local integration

**Scope:** a measurable, paper-safe slice of the existing integration branch.
This is not a deployed desk, continuous service, or engine-parity claim.
The native Flutter chart, Pine engine, Replay, historical fixtures, and paper
risk policy have not changed in this batch.

## Connected data path

1. The owner pre-approves the development CSV SHA-256, its exact audit manifest
   SHA-256, and planned study size. The existing provider validator rejects
   gaps, duplicate times, incomplete bars and invalid market metadata.
2. `warehouse.py` writes versioned, UTC monthly Zstandard Parquet partitions
   through DuckDB. One host writer lock, verified ordered round-trip, fsync and
   an atomic same-filesystem rename protect publication. Readers pin the
   published receipt and verify relevant Parquet hashes. SQLite still stores
   operational queue/lease/ledger state. The warehouse is not an operational
   database or an ingestion path for final holdout.
3. `indicator_reference.py` compares independent SMA/EMA/RSI/ATR against
   TA-Lib, locating the first differing candle and checking warm-up masks.
   This is Python math parity only, not Pine/TradingView parity.
4. `scheduler.py` uses APScheduler cron rules in Asia/Aden, storing UTC slots,
   an outbox and an audit trail in SQLite. The worker consumes the same
   content-addressed development seed. Late slots outside the grace window
   are skipped. Stale leases may recompute; the durable enqueue ID and
   result publication are protected against duplication. Rechecking the same
   development data creates no new evidence and never opens the final holdout.
5. `read_api.py` serves owner-pinned archive receipts, job status, and verified
   research reports. The 13 named roles in `access_policy.py` are permission
   contracts, not running agents. API credentials grant only the named
   reads; no execution, paper permission, write, holdout, or risk override
   is exposed. Operator-managed development and judge directories must
   remain genuinely separate. Do not inject these tokens into research code.

## Reproduce

Install the pinned profiles; the constraints apply to Linux x86-64 CPython
3.12 and do not claim an audited deployable SBOM or wheel hash lock for other
platforms.

```sh
python -m pip install -c quant_lab/constraints-infrastructure-linux-py312.txt   -r quant_lab/requirements-infrastructure.txt
PYTHONDONTWRITEBYTECODE=1 python -m unittest discover -s quant_lab -v
python quant_lab/reproduce_binance_smoke.py OFFICIAL_ZIP_DIR NEW_SAMPLE_DIR
python quant_lab/infra_verify.py APPROVED_DEVELOPMENT.csv APPROVED_MANIFEST.json NEW_PRIVATE_DIR   --source-sha256 PINNED_CSV_SHA --manifest-sha256 PINNED_MANIFEST_SHA --study-bars 744
```

Use the public checksum-pinned archives linked in [README](README.md) for the
reproducibility smoke, not confidential holdout. The integration test uses
a controlled clock, moves a single 08:00 Yemen occurrence to 05:00 UTC,
restarts the dispatcher, proves no duplicate publication and disables the test
schedule afterwards.

To opt in to a repeat research check on a previously completed local seed:

```sh
python quant_lab/scheduler.py --root OWNER_PRIVATE_SPOOL register nightly-repeat SEED_JOB_ID --hour 1 --minute 0
python quant_lab/scheduler.py --root OWNER_PRIVATE_SPOOL tick
python quant_lab/local_worker.py --root OWNER_PRIVATE_SPOOL work-once
```

An environment-managed dispatcher/worker is still needed on the chosen host.
For the read API, configure `QUANT_LAB_READ_ROOT` and the owner secret, optionally
`QUANT_LAB_READ_ROLES_JSON` mapping roles to distinct injected tokens.
`QUANT_LAB_ARCHIVE_ROOT` and `QUANT_LAB_ARCHIVE_PINS_JSON` (dataset SHA to
receipt SHA) must be provided together; only these owner-pinned development
receipts are shown by `GET /v1/data-center`. That endpoint checks **receipt**
integrity, not every Parquet file, and never claims a live feed. Parquet
integrity is separately validated on query. No credential values belong
in Git, reports, terminal history, or URLs.

## Measured results

Host: Linux x86-64 cloud development workspace, CPython 3.12, no live feed.
Sample: 595 hourly Binance Spot BTCUSDT development candles. Source
fingerprint `0f5836f30164b475e79b972d3a0b2d1b1ac64af34544f26650abf8b209f98dac`.
Five separate process runs of the integrated path:

| Measurement | Median |
|---|---:|
| Strict CSV audit | 9.90 ms |
| Read + compress + round-trip + fsync Parquet publish | 207.01 ms |
| Hash-verified DuckDB/Parquet query with fresh connection | 28.10 ms |
| Local research worker with receipt, 800 configurations | 298.78 ms |
| Restarted slot enqueue + research worker recheck | 322.34 ms |
| Whole-process CPU time, including native startup after entry | 2.137 s |

Maximum peak RSS across these five processes: 115,640 KiB. About 2,678
configurations/second for this narrow sample, not strategy families/second,
market latency, or production throughput. Parquet held all 595 rows exactly
and shrank the 99,483-byte CSV to 19,500 bytes excluding its receipt. Verified
DuckDB query cost more than direct CSV audit on this small sample; no
speedup claim. TA-Lib reference: 2,326 computed values matched across four
indicators; independent warm median 7.32 ms over 31 audits. Jurisdiction,
provider credentials and historical sampling are unchanged. No candidate
passed the existing validation threshold.

## Changed files and dependencies

- Warehouse: `warehouse.py`, `test_warehouse.py`,
  `requirements-warehouse.txt` (DuckDB 2.0.1).
- Calendar/worker handoff: `scheduler.py`, `test_scheduler.py`,
  `requirements-scheduler.txt` (APScheduler 3.11.3, tzlocal 5.3.1).
- Indicator reference: `indicator_reference.py`, `test_indicator_reference.py`,
  `requirements-indicators.txt` (TA-Lib Python 0.6.8, NumPy 2.2.6).
- Read contracts/API: `access_policy.py`, `test_access_policy.py`,
  `read_api.py`, `test_data_center_api.py`; retains FastAPI from the prior batch.
- Repro/CI/docs: `infra_verify.py`, `requirements-infrastructure.txt`,
  `constraints-infrastructure-linux-py312.txt`, CI YAML
  `.github/workflows/quant-lab-tests.yml`, `DEPENDENCIES.md`,
  `INFRASTRUCTURE.md` and `README.md`.

[Dependency and license review](DEPENDENCIES.md) covers all ten requested
projects. Only the components above are dependencies in this batch.

## Limits and next engineering gates

Next: an explicit Binance-only public market-data adapter and ingestion
recovery, then external backtest/indicator bridges with exact source/clock
semantics and independent fixtures. Live WS, cTrader broker evidence,
QuantStats reports, skfolio, Pine/Freqtrade/VectorBT parity, Android chart
benchmarks/UI, full 13-agent runtime, deployment/TLS/alerts/backups and
high-volume load tests are not complete. No trading activated, no cloud
purchase, no main merge and no APK.
