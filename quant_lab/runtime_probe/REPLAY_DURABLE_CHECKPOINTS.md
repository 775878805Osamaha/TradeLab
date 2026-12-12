# Private, opt-in causal Replay checkpoints

The default Replay worker still uses memory only. On a trusted POSIX host,
set `TRADELAB_REPLAY_PRIVATE_CHECKPOINT_DIR` in the **worker's environment**
to a dedicated directory owned by the worker UID with no group or other
access. Neither source code nor JSONL commands can choose a path. On a
closed committed cursor the optional JSONL `persist` command takes only the
usual version, command and generation fields. It returns the written byte
count. Reopen with the same validated frozen input and seek; `processed_bars`
and `checkpoint_cursor` retain their existing meanings. Python hosts may
instead pass `ReplayCheckpointStore` and use explicit `persist_checkpoint()`.

The disk budget defaults to 64 MiB of retained compressed files (24 entries,
8 MiB per file, 32 MiB expanded per file); an atomic write can temporarily
use one extra bounded staged file, plus the tiny seal/lock files. Files are
owner-only, descriptor-relative and authenticated before decompression.
The seal stays in that directory across restarts. Contents are **not
encrypted** and can contain private evaluated values, orders and chart
state. Do not put this directory in a synced/shared folder or repository.

The cache binds the exact source, supplied parameters, market feeds,
availability and Replay route, Python version, kernel sources and checkpoint
format. Only confirmed causal state is restorable. Immutable source data and
raw/Heikin-Ashi projection caches are not persisted. A supported computed
request retains its evaluated value prefix and child state and rebinds
its sealed timing to the declared feed. In-memory anchors remain an
independent optimization. Invalid input, corrupt files, or unsupported state
never authorize lookahead; restore falls back to an older eligible anchor
or a full causal rebuild. Saving can fail without changing the live frame.
There is no pickle, dynamic import from serialized tags, or loaded reducer.

Unsupported cases are explicit: provisional ticks, nested computed request
children, journal/index-backed state, unsupported Python value types, and
non-POSIX durable storage. This is not automatic app activation or an Android
survival claim; a host needs to enable it deliberately and decide which
checkpoints to persist. A first visit still has to evaluate bars not yet
reached. An optional ahead-of-time index can move this compute to an explicit
generation step, not eliminate it.

A Python host with a private store can call
`prepare_index(ordered_targets, authorized_through=N, cancelled=..., progress=...)`.
This never runs through the editor wire. It forks the pristine causal seed,
keeps the visible session and clock untouched, and reports only progress counts
and bytes. The worker cannot approve its own prefix; the trusted caller must
exclude holdouts and protected data. Interrupting a prewarm leaves only
individually complete checkpoints; corrupted or stale entries never advance
the visible session.
