# Isolated full Replay audit on Linux

The standalone host may explicitly request two to four workers:

```python
from pine_replay_index_inspection import verify_index

# replay is a locally constructed session on an owner-authorized index.
checked, rejected = verify_index(replay, authorized_through=confirmed_bar_count, workers=4)
```

This runs only in an otherwise single-threaded Linux host main process. It is
not available on Android, in Flutter, or by request over the Replay wire. The
default is still sequential and no audit workers are launched by default.

Every worker opens and authenticates its own requested records, validates delta
base commitments, decodes the bounded authenticated format and restores
against a fresh seed with the original graph, broker and causal checks. Only
one status byte per record crosses a pipe; no path, key, cursor, state, market
rows, frame, or pickle crosses it. Progress reports counts, and partial counts
do not certify a subsequent seek. Cancellation, worker failure and invalid
process output abort the audit. All child processes are reaped, and a closed
parent control pipe tells remaining children to stop.

The worker option increases concurrent process memory. It does not change the
storage layout, checkpoint limits, record checks, or runtime provenance. Do
not enable it as an Android or app default based on a Linux measurement.
