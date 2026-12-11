# Replay IPC ownership follow-up

This is limited to the opt-in Flutter Replay process. The 16 MiB wire limit,
one-in-flight response lane, command timeouts, generation checks, progress
records, cursor fence, terminate/reap protocol, and C/Python engine paths are
unchanged. No Android APK or production chart change is involved.

Previously multiple stdout chunks became a contiguous UI-side byte array;
the transferable decoder buffer then copied the same payload again. Large
frames now preserve typed byte views and pass them to the decoder's single
contiguous transfer. The transport drops raw chunk references synchronously
before it awaits the decoder, including the frame retained by StreamIterator
while idle. Small progress records still decode inline. The bounded reader
pauses at each completed response; no producer-side response queue was added.
Authentication and causal playback semantics are unchanged.

On Linux, the Stage 31 90,000-row synthetic transport fixture was replayed
through a real Python process pipe, one logical CPU, three distinct ABBA
experiments, 14 timed seeks per arm and two warmups before each batch of
seven. Output was 3,780,021 normalized bytes, SHA-256
`fb23486ef69683a238364ba9a5508377799b5e6c8ade7b273e6df0e960acfa76`
in all variants. Interpret only within each experiment; load differed
between experiments.

| Variant, compared with Stage 31 in its own ABBA | Wall median | Worst 2 ms timer-sampling gap per seek, median | RSS high-water median |
| --- | ---: | ---: | ---: |
| One-copy typed chunks and early release, retained in isolated preview | 452.03 → 412.12 ms | 52.10 → 51.53 ms | 466.36 → 459.60 MiB |
| Streamed UTF-8+JSON in decoder, not retained | 362.64 → 386.27 ms | 52.06 → 44.67 ms | 478.98 → 470.84 MiB |
| Streamed UTF-8+JSON plus reviver sealing, not retained | 442.11 → 528.76 ms | 46.04 → 52.37 ms | 450.13 → 455.32 MiB |

The retained variant structurally removes a full-frame copy and lifetime
on the UI isolate. The small timer difference is not proof of a stable
responsiveness win; the 60 Hz / 120 Hz render budgets are not established.
Current RSS sampled after seek was 363.82 → 367.27 MiB in that experiment;
there is no across-the-board RAM reduction claim. These synthetic transport
figures are not full Replay timing, Flutter raster performance, or Android
device evidence.

Tests cover a Unicode code point split across transferred chunks, over-limit
frame rejection with a queued seek, child death mid-frame followed by a fresh
worker, malformed UTF-8, cancellation before and during decode, immutable
output, and stale symbol/timeframe fencing. The Linux C/CPython+Dart FFI and
actual Python Replay gate still runs separately. See
[Stage 31's physical Android verification plan](REPLAY_FLUTTER_STAGE31.md);
no Android acceptance, device touch measurements, or TradingView parity
is claimed by these transport changes.
