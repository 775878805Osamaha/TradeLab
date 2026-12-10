# Stage 13: kill-and-restart proof for the offline research worker

This is a diagnostic around the existing `LocalLab` and SQLite queue, not a
new scheduler or deployment. Research selection, risk rules, roles, and
engine remain unchanged. Each started worker was a separate Python process,
with Linux seccomp network denial (IPv4 and Unix socket creation verified
EPERM). No private holdout, broker, or trade route was opened.

## Tested failure boundaries

Used the existing [official Binance Spot BTCUSDT archive](https://data.binance.vision/data/spot/monthly/klines/BTCUSDT/1h/BTCUSDT-1h-2025-01.zip)
with SHA-256
`e7f2aaa5396a8062a57ab29ce9fab2d76b2c84ec58815d4ab7b3fe16f78c7118`.
Only 595 of 744 closed January 2025 1h bars form the development fixture; the
149 public tail rows were not passed to market-data parsing or the worker.
Clean execution ran the existing 800-variant development path, with zero
validation survivors.

| Fault | Protocol | Verified |
|---|---|---|
| After SQLite claim | Generation one durably claimed; worker paused before research; actual separate process terminated by SIGKILL. | Restart waited for real lease expiry, reclaimed generation two, and committed exactly one report. |
| After artifact fsync, before queue completion | Generation one produced the verified content-addressed report, then paused before commit; killed by SIGKILL. | Existing artifact was read and checksum verified; restart recomputed into the same immutable digest, with only one queue completion commit. |

Both recovery trials passed a stale generation-one publication attempt **while
the generation-two lease was running** and a second attempt after completion:
both rejected by the existing lease fence. The duplicate request copied no
new queue job, and a reopened worker found no pending job. Recovery's durable
audit sequence was
`queued → claimed(1) → expired_queued(1) → claimed(2) → completed(2)`.
The diagnostic does not claim exactly-once computation: work after the failure
can repeat, but the job's successful result publication is fenced.

The clean report, both recovered reports, and the orphaned artifact were
byte-identical at SHA-256
`0bf0cd15df8fa72bdcbe6ec360d26c12c0ed07805bed9e4e15f8efde18994110`.
Three complete repeats agreed with this digest and the same semantic history,
with host median 6.259 s (6.067–6.342 s), including process startup and the real
two-second expiry waits. This is a fault-recovery timing, not cloud recovery
or engine throughput. Default tests: two pass and one optional
public-fixture skip. Isolated fixture tests: all three passed.

The evidence does not prove recovery for whole-device power loss, filesystem
corruption, worker code upgrades, DuckDB/portfolio/performance stages, or
external queue deployments. Future acceptance must independently pin the
dependency/workflow version for resumption across upgrades and add durability
tests at the chosen hosting boundary.

```sh
python quant_lab/research_process_recovery_stage13.py /path/to/archive-directory \
  --acquired-utc '2026-12-10T09:13:06+00:00'
TRADELAB_STAGE13_ARCHIVES=/path/to/archive-directory \
python -m unittest discover -s quant_lab -p test_research_process_recovery_stage13.py -v
```
