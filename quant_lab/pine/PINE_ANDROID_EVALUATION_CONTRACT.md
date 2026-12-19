# Draft engine boundary for a future Android evaluation

Status: interface proposal only; no chart change, production selection or APK.
Use local reference and Android device conformance before adopting a backend.

| Boundary | Required content |
|---|---|
| Script input | UTF-8 source and SHA-256; effective typed Inputs and strategy properties; explicit Pine capability profile |
| Market data | Ordered bar chunks by provider-qualified symbol, timeframe and session; actual UTC open/close edges; exact numeric transport; hashes and native data sequence |
| Execution context | Dataset origin, mode (history/replay/realtime), update ID, confirmation status, exchange and display time zones, point value/ticks and option to reject unsupported future exposure |
| Indicator output | Bar/update identity, plot callsite + name, ordered values with explicit missing marker |
| Drawing events | Stable run-scoped object IDs, create/mutate/delete, coordinates and xloc mode, order within update, and commit or provisional marker |
| Strategy events | Separate requested price, effective threshold and actual simulated fill; event type, fill side/qty, position, fee, timestamp, evaluation/after-fill phase; offline or simulation only |
| Replay state | Prefix identity, current closed-bar position and requested context watermarks plus runtime/ABI version; invalidate, not reuse, a checkpoint if any identity changes |
| Errors | Machine code + Pine source location, execution context, permitted resource integer budgets; no price substitutions or partial commit on rejection |
| Runtime limits | Explicit script/graph/series/request/drawing budgets and cancellation, with time/memory usage telemetry; no unbounded backlog or arbitrary network in offline mode |

A deterministic serialized differential trace is the seam between the
Python reference and candidate backends. It must unify timestamps, preserve
decimal/currency units, distinguish null from absent and include checkpoints
only after committed bars. Bind result delivery to a run and window ID;
cancellation must not mutate later output. Publish trace hashes, not private
input or account data. Do not identify a production ABI version yet.

Candidate limits to validate on physical devices, not promises: on a fixed
listed midrange Android device, history runs off the UI thread, ordinary
confirmed Replay steps p95 ≤ 33 ms, complex-indicator updates p95 ≤ 100 ms,
and additional peak process RSS ≤ 128 MiB on a 5k-bar/3-context reference.
On a lower-tier physical device repeat with p95 ≤ 67/200 ms and same memory
budget. Measure cold startup, app size and 50k/100k scaling separately; keep
the existing chart responsive and cancel work within 100 ms via batch
boundaries. The current multi-minute desktop Forever result does not pass
a shipping criterion.

- **Dart runtime/isolate:** offline and low deployment overhead, but costly
  semantics port and must measure isolate marshaling and exact numeric data.
- **Native runtime/FFI:** offline with potential memory/CPU advantages; pay for
  multi-ABI builds, tracing, lifecycle/error boundaries and type portability.
- **Embedded Python:** potentially fastest reference reuse, but package sizes,
  startup, native Python support and update/cancel latency need measurement.
- **Service runtime:** smallest client engine, easiest reference reuse; requires
  connectivity, authentication, privacy and quotas; use only in an authorized
  environment; never replace the required offline product story silently.

Compare all candidates first on tiny own fixtures, four real archived suites
(AHV10, Fractal, Forever, ordinary indicator), repeated deterministic replay,
and failure/recovery on a chart that stays unchanged. A missing native
TradingView reference or unsupported margin behavior is a failed gate, not
permission to substitute a heuristic.
