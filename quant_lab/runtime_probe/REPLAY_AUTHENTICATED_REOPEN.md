# Authenticated Replay reopen

The isolated Replay worker's normal `open` builds the causal seed only. To
discover retained checkpoints, the trusted host can send the read-only
`inspect_index` command after opening. It has no fields beyond the standard
version, command and generation, and is authorized only for the configured
host provenance and upper bound. For a matching packed store it returns
`authenticated_index_candidates`, **not** a verified checkpoint count. No
anchor cursors, outcomes, or future observations are returned.

Discovery verifies each existing pack directory's HMAC and exact record
ranges against the safely opened file. It reads no compressed records and
does not deserialize objects, change the live cursor, warm a trusted state
cache, or write any checkpoint. The layout and 64 MiB/24 pack/8 MiB limits
are unchanged. Each seek still reopens its candidate, checks its manifest
and record HMAC, authenticates and binds the delta base, checks bounds and
types, restores and validates the graph, and then commits only a valid
frame. Failure allows causal fallback. A manifest whose record is damaged
can therefore still appear in the candidate count, without being usable.

Trusted Python callers can request `verify_index(authorized_through=...)`
on a separate Replay worker for an explicit full read-only audit of admitted
candidates. Its progress callback receives checked/total/rejected counts
only; the iterator checks cancellation and never publishes a frame. Check
the count against the expected index plan to catch missing manifests. The
audit does not confer trust on later seeks. The host-only JSONL command
`verify_index` uses the same fixed authorization and generation fence as
`inspect_index`; its `index_audit_progress` events carry checked/total/rejected
counts, and the final `index_audit` reply carries checked/rejected counts.
The isolated Flutter UI does not invoke this explicit command by default.
For an interrupted build or a checkpoint repair, continue to use the explicit `prepare_index` path.
These are distinct operations, so timing directory discovery against full
deep verification must not be reported as speeding up the same work.

For a trusted isolated Flutter binding paired with the packed worker, set
`PineReplayIndexPlan.allowFastInspection` to expose **فحص فهرس Replay سريعًا**
as a separate operation. It launches the private worker, accepts only the
count-only generation-matching response, and does not steer the visible
Replay worker. The UI describes the count as authenticated directory entries
without verified state. The existing build/deep resume action remains
separate, the feature is opt-in, and the same process retirement/generation
fence handles cancellation and symbol/feed changes.
