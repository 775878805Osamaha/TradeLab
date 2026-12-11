# ADR: keep the full Replay verification context separate from Flutter Preview

**Decision:** do not mount, truncate, rewrite, or relabel the 638-anchor lab
index as a Flutter Preview index. Keep the existing isolated Preview transport
and limits intact. The earlier 4,170-movement host result remains evidence
for its pinned harness only. This record approves no device deployment, data
import, key movement, production routing, or APK.

## Why the current routes are not interchangeable

| Property | Embedded Android Preview | Pinned AHV full lab |
| --- | --- | --- |
| Session shape | 1–4 workspace scripts within 4,096 closed chart rows; current preview entry rejects supplemental feeds | 11,481 closed rows, the pinned AHV script and settings, confirmed chart and separately observed higher and peer feeds |
| Preparation | At most 16 targets per request; this is **not** a cap on every historical anchor that an existing properly authorized local audit could count | 638 positions at stride 18, including the terminal cursor; 4,170 separately oracle-checked movements |
| Segment storage | Fixed signed app-private directory, segment width 172 | 24-pack layout computed as `ceil(11481/24) = 479`; independently authenticated packs |
| Runtime contract | Series/script/options validated by the existing offline wire protocol | Uses the complete pinned execution profile, including observed feeds, exchange clock, scale, point value, sizing, margin, and diagnostic model options, not just the script text |
| Scheduling | Serialized FFI commands; default deadline 15 s, hard command maximum 45 s; in-process failure is not a disposable worker crash | Longer owner-authorized offline build/verification; prior host timing is not a physical Android/FPS or per-command certification |

Enforcement links:

- [Flutter admission and queue](../flutter_app/lib/pine_runtime/pine_embedded_replay.dart);
  [Preview route/receipt](../flutter_app/lib/engineering_preview/main_preview33.dart);
  [signed host](../quant_lab/runtime_probe/android_preview_replay.py).
- [Pinned lab shape and disk budgets](../quant_lab/replay_lab/termux_private_replay.py);
  [segment sizing](../quant_lab/pine_replay_segment_acceptance.py);
  [observed feeds and pinned runtime profile](../quant_lab/pine_replay_acceptance.py).
- [Provenance](../quant_lab/pine_replay_checkpoint.py) hashes engine/codec
  versions, ordered source/config and all primary/supplemental bar data,
  and optional causal context binding. It is not a transferable display ID.
- [Pack format](../quant_lab/pine_replay_checkpoint_segments.py) requires the
  original segment width and codec for a directory; per-record provenance,
  bounds, MAC and delta-base checks still apply.
- [Worker protocol](../quant_lab/runtime_probe/replay_worker.py) does not accept
  caller-provided store directories, keys or route authorizations as commands.
  The UI's count receipt is not a substitute for backend verification.

Splitting chart input into 4,096-row replay windows changes the profile, causal
state and index route; appending such results doesn't reproduce the full oracle.
Issuing multiple 16-target commands does not change the row/feed/route gates.
Copying pack files, re-signing different bars, switching the owner key, or
rebinding the route ID would not preserve verification. Do none of these.

## Alternatives

1. **Keep verified offline processing outside Preview (approved implementation
   unchanged).** Preserve the owner-operated, separately audited Termux/lab
   workflow. A Flutter host may display a clearly labeled *scope* or sanitized
   terminal report, not a claim that the 638 points are mounted. Do not expose
   local source or files, sealed packs, signing material or raw market data in UI
   diagnostics.
2. **Dedicated full-context route, only after owner approval (future design).**
   Keep the 4,096-row/16-target preview unchanged. A separate trusted host would
   admit a versioned, owner-approved full context by opaque, non-exportable
   handle; it computes and rechecks exact provenance internally. Neither Flutter
   nor a user-edited script can supply an index path, HMAC key, provenance, or
   approval flags. A read-only viewing lease should contain only a causally
   revealed, bounded viewport and sanitized counts/metrics. Seek results stay
   on the matching route and generation; future bars or prefetch state must not
   appear in playback frames. Background indexing has its own process/lifecycle
   and cancellation so the isolated UI does not lengthen current deadlines or
   freeze while verifying. Open/authentication must fail closed on changed
   runtime, session, dataset, format, profile, key or route.
3. **Reject expanding or remapping the current Preview route.** Increasing
   4,096/16, disabling supplemental-feed gates, repacking files in place or
   weakening HMAC/provenance would erase a real boundary, not add verification.

## Prerequisites for a future decision

1. Owner approval for the exact purpose, device/host and source bundle, and a
   separate authorized storage/key custody plan. Preserve 64 MiB total,
   24 packs and 8 MiB per pack unless a later explicit decision changes them.
2. Fail-closed synthetic tests for mismatched declared and actual shapes,
   wrong scopes, versions and keys, missing feeds, alternate OHLCV/profile,
   corrupted/truncated/replayed records, interruption and stale generations.
   Verify exact expected target IDs, not just the number 638.
3. Full pinned builds under the same limits, then all 4,170 oracle movements.
   Respect the agreed ARM64 conditions and report p99, max/≥1s movements, CPU,
   RSS, HMAC/restore/frame stages, cancellation and no leakage. Reference-host
   and on-phone Flutter/gesture evidence remain separate.
4. Confirm no change to charts, order/risk policies or production deployment;
   seek separate consent before any app package/signing work.

The [metadata preflight](../quant_lab/replay_lab/preview_index_preflight.py)
only explains incompatibilities from declared dimensions. It does not read an
index, accept a path, open assets, check a MAC, produce a capability, or imply
permission if it returns no detectable blockers.
