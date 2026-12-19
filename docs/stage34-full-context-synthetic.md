# Stage 34: standalone synthetic full-context Replay host

This is an executable lab prototype for the separate host route in the
[full Replay ADR](stage34-full-replay-admission.md). It is neither wired to
Flutter nor registered as a production/preview capability. It does not access
AHV private source, market files, credential material, or an existing index;
its primary and peer observations are deterministic generated data. No APK
or network is required.

## Run from the repository

```sh
cd quant_lab
PYTHONDONTWRITEBYTECODE=1 python -m unittest replay_lab.test_full_context_synthetic -v
PYTHONDONTWRITEBYTECODE=1 python -m replay_lab.full_context_synthetic
PYTHONDONTWRITEBYTECODE=1 python -m replay_lab.full_context_synthetic --full-count-shape
```

The quick fixture has 144 bars/eight anchors. The full-count fixture has
11,481 bars, stride 18, 638 exact targets and 479-bar storage segments; it
uses the same configured 64 MiB total / 24 packs / 8 MiB per-pack limits.
It reports authenticated anchor audit counts, actual pack footprint and
restore tier separately. All outputs describe **synthetic Linux evidence**,
not the protected AHV reference or a device latency/4,170-movement receipt.
The CLI creates a private temporary store and discards it on exit.

## Architecture and verified controls

- The prototype's owner-local issuer signs the exact route, authorized prefix,
  exact anchor positions, segment geometry and budgets. The host verifies the
  HMAC before opening the store. Route computation uses the real Replay
  provenance function, binding implementation/format, generated chart and
  peer feed values, and synthetic session/panel/availability. Issuer and host
  are trusted local Python code. No file-input or wire approval command exists.
- A persistent owner-only store marker binds that contract to the local pack
  seal using a separately domain-marked HMAC. Wrong/missing marker, altered
  scope, different signing context or changed seal must not reuse the packs.
  Underlying pack authentication, checksums, decompression budget and route
  checks are unchanged. The pack seal is not returned to a viewer.
- The in-process opaque lease is an identity object, not a string/path client
  can submit. Commands serialize, stale leases are rejected, and a callback
  cannot re-enter the host. Progress contains counts, never future state.
  Preparation uses a detached causal engine and its checkpoints remain
  individually valid after interruption. Audit checks actual target IDs as
  well as deep record authentication/restore and loss/rejection counts;
  equal numbers of different authenticated anchors do not pass.
- A viewer can receive only a bounded window of revealed primary bars and a
  single derived synthetic indicator scalar at its cursor. A different
  future primary/peer suffix cannot change an earlier authorized projection;
  requests above the approved prefix are refused.
- A corrupt record becomes a rejected anchor and an incomplete deep audit.
  If possible, the checked Replay engine restores a prior authentic state
  and causally recomputes the gap without publishing corrupt state or editing
  the index. Restarting the lab simulation creates a new opaque lease.

## What would be needed beyond this prototype

This module's Python attributes, factory, test fixtures and callback API are
not an untrusted process boundary. The exact pinned non-synthetic route would
need fresh explicit owner approval for dataset/profile, native process and
key/storage custody. A dedicated host/transport would have to enforce IPC
limits, bounded authorized viewport and generations independently of Flutter;
the existing preview's 4,096/16/deadline controls must not be extended.
Then run measured full source parity (all 638 exact anchors and all 4,170
pinned movements) and failure/interruption/FPS/ARM64 tests on the separately
approved native route. Until then this prototype authorizes no data transfer,
key movement, signing, change to market/trading policies or app installation.
