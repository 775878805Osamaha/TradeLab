# Private prepared Replay opening and FFI candidates

The isolated Replay host can reuse a compact UTF‑8 JSON input snapshot already
published by its owner. A cancellable short-lived isolate reads one regular file
under the existing 16 MiB cap, supplies the generation at command dispatch, and
returns owned bytes via isolate exit. The path never crosses into the Python
worker. Original snapshot bytes are preserved, so the worker's strict JSON
parser still rejects duplicate keys; CR/LF cannot create a second command.
Rejected pre-dispatch input does not consume a generation. Disposal closes the
single ordered process lane and waits for preparation and process retirement.
There is no change to parser limits, authentication, stores, native checksum
gates, or the regular map-based `open` path. The snapshot must be stable and
app-owned; this is not an import of arbitrary external attachments.

A separate in-process FFI option encodes with the native UTF-8 JSON encoder and
consumes a bounded native result view synchronously on its worker, creating only
managed Dart JSON values before the job is released. It removes a full output
copy without letting pointers escape the job. The option remains **off by
default**; neither FFI cancellation ownership nor generation fencing changes.

## Linux controls

Same logical CPU and Dart AOT build, same real CPython Replay application worker,
90,000 synthetic closed rows and a 4,868,757-byte input snapshot, two ABBA
blocks, 28 timed opens per variant after two warmups per arm:

| Median per-open measurement | Map-based | Existing private snapshot |
| --- | ---: | ---: |
| Longest gap in 2 ms Dart timer sampling | 106.068 ms | 12.301 ms |
| Overall open wall time | 612.917 ms | 626.393 ms |
| Dart high-water RSS | 131.150 MiB | 69.492 MiB |
| Dart current RSS | 73.369 MiB | 61.178 MiB |

Worst timer gap fell from 219.465 to 23.473 ms. Every post-open plot payload
matched; normalized output SHA-256 was
`64678e0e7a77d2c23430e26a674e77561ae341e4eee30b07c22bbbc2676e792d`.
The snapshot existed before each timed run. Its creation was recorded
separately (70–131 ms in this fixture); this is not a serialization speed claim.
Dart RSS excludes the child process. The fixture targets large **open inputs**,
not the earlier large **seek responses** or any Android Flutter frame budget.
Open elapsed time did not improve consistently.

Separate native ABBA, real C/CPython/Dart FFI and 256 bars × 40 plots, 12 timed
runs per variant, all outputs identical. Median high-water 50.59→49.23 MiB but
wall 169.02→201.12 ms and tail gaps mixed; no performance adoption in the default
lane. File-open snapshot and FFI experiments cannot be combined as one result.

Smoke coverage: ordinary versus prepared actual engine output, Unicode source,
bounded frame and injected newline rejected before dispatch, duplicate keys
rejected by the real worker, cancellation and queue closure, save/reopen of an
authenticated checkpoint and recalculation count zero. Thirteen direct Linux
C/Python and Dart tests were run separately. The Flutter widget journey now uses
the prepared path through the real host bridge and worker when CI runs it; this
does not assert Android execution.

## Physical Android gate

Use a separately approved, independently identified profile test application,
not the installed app. On the same phone, test a cached open and an uncached
open separately, then a large seek result, rapid concurrent touches and symbol/
timeframe change, cancel, restart, and authenticated reopen. Take a paired
Perfetto FrameTimeline and Flutter UI/raster timeline, correlate prepare/write/
worker/decode/publish spans, and report input size, foreground/background state,
refresh rate, frame and touch-to-present percentiles, jank, current/peak RSS,
and total elapsed time. Keep the opt-in unit/host and Termux results separate.
The Android process launcher, full package/FFI and movement acceptance are not
proven by the Linux evidence.
