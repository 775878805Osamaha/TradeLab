# Stage 25 Android ARM64 direct parity

## Executed on owner Samsung handset
The owner supplied the original synthetic receipt after running the pinned
existing ARM64 Bionic/C/embedded CPython CLI directly from Termux, without
ADB. The offline strict verifier checked it against the archived payload
manifest and Linux projection: API 33, aarch64 / arm64-v8a, 4,096-byte memory
pages, 906 payload files and 41 probe files, three runs of five matched frames,
three pre-start and three in-flight cancellation checks. The process wall times
were 0.956867, 0.948199, and 0.968153 seconds per batch. This is verified
owner-supplied evidence, not hardware attestation.

Original private receipt SHA-256:
`456973a7315fe6eb0a766b22bcf78afce6c859aee67cb978e4e514a6e12467dd`.
The pinned Linux projection SHA-256 is
`e49abbeb81b87642cdd610ea0bfa1772388c7324c6a19a5aac6c0bd28581b1db`.
No receipt bytes or account details are published in Git. This closes the
synthetic 4 KiB handset gate only, not full-engine C/CPython bridge, 16 KiB
on-device execution, Dart/Flutter, application isolation, or touch timing.

## Full private Stage 25 engine deck
The opt-in deck runs the exact repository's Python Pine runtime in **Termux's
installed CPython**, not the older embedded bridge used above. This allows full
engine verification without changing the app or requiring ADB/root/APK.
Linux workstation preparation pins the original workbook/87 inputs, preserved
feed and indicator exports and the independent causal oracle. No private input
is contained in the public launcher. Do not publish the private deck or traces.

The deck preflight authenticates every copied source and input against the
independently supplied manifest SHA-256 before adding source to the import
path. Run one case per process to measure CPU time, wall time and peak RSS.
No receipt is committed on mismatch or cancellation; a prior receipt is not
overwritten. Send only result JSONs from the receipts directory.

| Case | Gate |
| --- | --- |
| `check` | ARM64/API/page-size, manifest, pinned IANA time zones, available private storage |
| `ahv` | 11,481 frozen-extension bars; exact three Linux ledger digests; 238 closes, 461 fills, 15 liquidations; 2,673 original observation fields |
| `fractal` | 78 exact ordered native events, 576 matching ordered geometry/text snapshots; no style claim |
| `forever-replay` | Archived 4,608-bar Replay, 157 exact ordered results; distinct from strict causal mode |
| `forever-long` | 10,944 historical-reference bars / 180 events, unchanged existing 250,000-cell **diagnostic-only** cap; 185,017 live cells, 53,502 references |
| `replay-build` | 359 authenticated checkpoints at stride 32, 64 MiB / 24 packs / 8 MiB per pack, 238/461 |
| `replay-seek` | Reopen the on-device index in a new process; 170 sealed independent oracle comparisons, p99 / max / re-executed bars |

Keep the deck in private Termux storage. Ctrl-C cancels local work. Start with
`check` and `fractal`; leave `forever-long` for when the phone is cool and has
sufficient charge. No thermal reading or phone performance is inferred from
host tests. This acceptance mode has no ordering or broker credentials.

## R2: Android 13 / Termux Python 3.14 receipt publication

The owner observed `AttributeError` in receipt publication and independently
verified `os.link available: False`. This was a launcher capability issue
during preflight; it did not represent a Pine engine or fixture failure.

R2 uses an owner-only nonempty staging directory, syncs the completed JSON
and directory, then renames the directory within private storage. POSIX
rename refuses replacing an existing nonempty case directory. Prior flat
receipts are also recognized and preserved. Expected path:
`receipts/<case>/<case>.json`. Interrupted pre-publication writes leave no
successful receipt. An app can re-use the original extracted input files
with the standalone R2 launcher. R2 full ZIP changes only the launcher,
and all 120 other archive members (including the manifest, engine, and
fixtures) remain byte-identical. Tests remove `os.link` entirely and exercise
simultaneous writers, interruption, legacy output preservation and strict pins.
The new launcher awaits a physical continuation receipt; no phone retest
is inferred from its Linux regression.
