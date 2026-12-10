# Packed causal Replay checkpoints (Stage 19, experimental)

The baseline 64 MiB RAM cache is unchanged. Legacy TLREP001 checkpoints remain supported by their own private directory. The opt-in packed store uses the same default 64 MiB disk, 24 physical files, 8 MiB per file and 32 MiB raw-record envelope. It permits at most 32 records per 1-D cursor segment, not 32 times the byte budget. A configured segment width is immutable within a directory. Coexistence with a legacy writer is rejected; migration means causal rebuilding, not copying files or relaxing a fingerprint.

`TLRPACK1` contains an authenticated manifest of ascending, nonoverlapping byte ranges. Each `TLRSEG01` record repeats the route and cursor, has an independent HMAC and can be a complete compressed payload or a compressed sequence of copy/literal commands referencing the first full record in the same segment. That forward-safe base must be older, have a valid HMAC, and have the exact declared raw SHA-256. The copy program cannot run arbitrary instructions, access the filesystem, allocate beyond the output envelope or follow another delta. Each authenticated JSON payload still passes lexical depth checks and the existing closed graph-schema validator. There is no pickle or external class lookup.

Reads are offset-bounded and hold the committed file descriptor through replacement; they do not deserialize unrelated anchors. Writes stage and fsync the complete changed segment, then atomically replace its entry and fsync the directory. Cache-only oldest segments can be evicted before publication to enforce the original physical quota. On ENOSPC, an interrupted write or cancellation a partially written segment is never used; the previously committed target segment remains usable unless removed externally. Other independently committed segments may already have been evicted under quota pressure, so absence means an older eligible seek or causal rebuild, not fabricated state. A killed process can leave a staged temporary file; the next successful writer removes abandoned stages.

The existing trusted-prefix host authorization still applies. Segment membership is computed by cursor position and fixed before measured seeks. No index state, output or raw prices from a cursor greater than the currently requested Replay cursor are returned. `prepare_index` progress carries counts only. These files are authenticated, not shareable or encrypted and must not be uploaded. Never run the index against a protected holdout.

## Reproducible private acceptance

Set `PYTHONPATH=quant_lab`; pass the owner-authorized frozen fixture directory, extension directory and exact source file. Do not publish those arguments/files. A generated oracle file contains hashes, not bar values, and should still be kept private:

```sh
umask 077
python quant_lab/pine_replay_segment_acceptance.py oracle FIXTURES EXTENSION SOURCE > oracle.json
python quant_lab/pine_replay_segment_acceptance.py build FIXTURES EXTENSION SOURCE NEW_OWNER_ONLY_STORE --stride 64 > index64.json
python quant_lab/pine_replay_segment_acceptance.py seek FIXTURES EXTENSION SOURCE NEW_OWNER_ONLY_STORE --oracle oracle.json > seek64.json
```

Use explicit separate store directories for each of 16, 32, 64, 128, 256 and 512 bars. To measure full packing without delta behavior use `--mode full` on both build and seek. Timing reports separate cold initialization, build CPU/wall, per-record encode/write, exact restored anchors, arbitrary disk-backed seeks, origin rebuilds, backward seeks and active/memory seeks. The default seek order is the earlier 170-action sequence, then 850 seeded uniform draws and 30 independent groups of five sequential draws. Exact oracle hashes include the terminal complete ledger. No output metric is a TradingView Replay semantics claim. Over quota, write records can be evicted or rejected; inspect actual retained positions rather than candidate stride alone.

This does not automatically choose an optimal stride, perform predictive lookahead, or make phone capacity claims. Select a profile only after actual end-to-end target measurements on the device class. Timing collected alongside other jobs is not a controlled ABBA comparison.

The opt-in `pine_replay_index_plan.adaptive_index_plan` can propose variable
anchor spacing from an authorized causal **per-bar CPU profile**. It requires
explicit total and per-bucket byte/cardinality limits, uses conservative bytes
per anchor, and minimizes the measured reexecution-cost proxy, not restore
latency. Pass the returned ordered `targets` to the same route-authorized
`prepare_index` interface. This does not enable adaptive defaults or assert
that a planned layout meets actual disk or device latency budgets.

## Stage 20: Experimental binary lanes

Set the trusted worker variable `TRADELAB_REPLAY_PRIVATE_PACK_CODEC=binary-v1`
only with a private checkpoint directory and the existing trusted pack span.
A binary directory cannot be opened as a legacy store or a JSON pack. The
default remains JSON for opt-in packs, and remains disk-free for ordinary
workers. The wire protocol cannot set this flag.

`TLRSEGB1` retains independently authenticated pack contents, exact provenance,
one validated older base and bounded inflate. The binary payload `TLRBN001`
uses fixed-width little-endian structural and numerical lanes plus a bounded
UTF-8 string dictionary. The restricted graph validator still binds only its
allowlisted state classes and restores graph aliases. The binary reader rejects
truncation, unsupported tokens, non-finite floats, overly deep structures and
inconsistent section lengths. Nothing on disk is imported, executed or passed
to pickle/marshal. The new runtime provenance invalidates earlier checkpoints;
it does not silently reinterpret a legacy record or change the production cap.

Private benchmark reproduction: use `--mode binary-delta` (or
`--mode binary-full`) with a fresh owner-only store. Keep both the original
`oracle` schedule and a distinct `oracle --seed NUMBER`. Seek can accept
`--new-oracle SECOND_ORACLE --progress NEW_PRIVATE_NDJSON`. The journal contains
validated ordinals/timing only, not state, prices or a success claim for
unfinished runs. The completion JSON separates the legacy 170, original
independent 1,000 and new independent 1,000, including non-exact disk cohorts.
Use the same authorized fixtures, source and runtime fingerprint. Do not use
this tool on a held-out dataset.

## Stage 21: Resume with validated state

A restarted trusted worker can reissue the same `prepare_index` plan. Every
reused exact anchor must pass MAC authentication, cursor and provenance
checks, and full closed-state schema restoration. Reused checkpoints
contribute to completed-target counts without rewriting the segment. A
missing anchor is derived from the closest allowed earlier valid state.
An invalid nonbase record can be replaced by that freshly computed state.
If a segment's base has failed and surviving dependent records prevent a
safe replacement, preparation fails closed; start a new private cache to
rebuild that authorized history. The visible cursor/frame does not move
while the isolated index is building, resuming, or cancelled.

No protocol fields were added. The existing signed source+dataset prefix
authorization and storage limits continue to apply. No store is enabled by
this change unless the trusted worker host was already configured for it.
