# Owner-local Quant Desk research transport (04C)

This transport runs the existing Python Desk journey from the Flutter Linux
workspace. It does not replace Pine or the existing orchestrator. The normal
UI sends a saved strategy plus a selected interval from the mounted catalog; it
does not import CLI reports. Installing the worker still requires a trusted
machine-local archive provision. There is no server or scheduler.

## Scope and provenance

The private host configuration contains `path`, `secret`, `symbol`,
`timeframe_ms`, `archive_sha256`, `closed_at_ms`, `tick_size`, and optional
`data_classification`. Use the existing TradeLab seal and an independently
approved key/manifest pin. The provision must be a regular owner-owned file
with no group/world access. Configure the worker root as owner-only 0700.
Secrets and paths are never part of requests, replies, or error diagnostics.

Only BTCUSDT/ETHUSDT Binance Spot, compatible fixed-duration frames and
400–2400 contiguous, fully closed candles are accepted. The worker reuses
`PreviewHistory` to verify the sealed archive manifest and consumed chunks;
it exports exactly the verified OHLCV values with exclusive close timestamps.
No missing columns (quote volume, taker side, depth) are substituted. The
existing study-plan contract describes these selected development bars;
the bridge does not open additional bars or a protected Holdout. The separate
comparison uses the same development tape and costs across Pine policies,
training prefix, five-bar embargo and a forward window. It is not independent
qualification or cross-engine parity.

Classification `synthetic_test` is for fixtures; the default
`host_attributed_archive` means the local seal is authenticated but market
origin is host-attributed rather than a cryptographic provider attestation.
Neither class is permission for execution. A trusted provision may admit one
archive at a time; the worker will not follow arbitrary client paths or download
network data.

## Bounded wire and recovery

All requests are strict NDJSON (32 KiB including the newline, one object with
unique fields). Set `id` to an integer from 0 through 2³¹−1. Reply envelopes
contain the same ID and either `result` or a fixed `error`. An overlong
frame closes the transport rather than parsing its suffix.

- `catalog`: read-only authenticated coverage and admission limits.
- `start`: exact keys `source`, `inputs`, `scope`, `archive_sha256`.
  Scope requires `provider`, `venue`, `symbol`, `timeframe_ms`,
  `start_ms`, and exclusive `end_ms`. The Pine source must explicitly
  declare v5/v6 and fit both its 24 KiB UTF-8 ceiling and the frame.
  Overrides follow existing registry scalar and naming limits.
- `read`, `pause`, `resume`: opaque 64-character `intent` ID of the
  saved app request. The existing engine experiment/session identities remain
  distinct and pinned. `read` exposes persisted rounds, evidence, Pine result
  and forward comparison when present. `pause` requests cooperative stopping;
  the visible state becomes paused at a safe boundary.
- `list`: at most 32 app jobs; metadata only. No full report or strategy
  bodies in the index.

One local owner lease allows one app transport per root, with one job thread.
CLI research keeps its own existing stage lease. Cooperative pausing is checked
during snapshot, Pine work, agent rounds and comparison. Once reopened,
a previously interrupted active job is paused, not scheduled automatically.
Resume reuses the same snapshot, strategy revision and committed agent
checkpoints; incomplete work in the interrupted stage can be recomputed.
Reopening a completed report does not execute the engines or reread the market
archive. The app disallows research output as execution authority.

## Android exclusion

The existing Android Replay service uses Kotlin/Binder pipes, JNI and embedded
CPython, but its pinned `prepare.py` intentionally excludes `_sqlite3` and
rejects unknown native dependencies. The Desk Python registry and worker
require real SQLite. This change does not alter that package, add an untested
JNI entrypoint, or claim an Android-native research bridge. The Linux app uses
the same bounded protocol over an owner-local CPython process. Android requires
a separately qualified, owner-private SQLite dependency, the Android process
admission and packaging checks, and a real device witness. No APK is built here.

The tests exercise the wire and compare the actual Python report reopening.
A passing Linux witness is not Binder, Android or Samsung execution evidence.
