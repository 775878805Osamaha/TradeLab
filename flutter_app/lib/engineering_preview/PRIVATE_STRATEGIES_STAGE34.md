# Private strategy entry points in the isolated preview

The picker offers three visible named entry points: AHV10, Fractal and Forever.
Selection asks the user to choose a local fixture through the existing Android
document picker; it is not a download, an automatic run, or an identity claim.
No owner-local source, data, secrets, receipts or fingerprints are packaged.
Ordinary Pine editing still accepts independently authored code.

The owner-local v1 import must identify the selected case and kind (AHV10:
`ahv10` / strategy; Fractal: `fractal` / indicator; Forever: `forever` /
indicator). These are fixture routing labels, not generated workspace IDs or
proof that a particular reference was used. The gate rejects an oversized
UTF-8 source or a companion feed that cannot meet the existing fixed-interval
contract. It does not alter rows, skip shorter sessions, infer missing
metadata or change the execution request. Normal fixture, replay and engine
validation still runs after intake.

| Case | Stage 34 status |
| --- | --- |
| AHV10 | Owner-local intake exists. The observed session-clipped 120-minute bundle is not executable through fixed-interval preview wire v2. A local diagnostic mapping all three feeds to observed intervals without importing the reference market profile still rejected the real script at the first bar in the tick metadata path. Correct width handling alone is therefore insufficient. Qualification requires a distinct sealed historical wire and independently verified symbol metadata/broker profile, followed by owner-local comparison of the full 238-close/461-fill preset; risk controls must not become editable fixture fields. |
| Fractal | The known local bundle passes the structural intake. Preview is not the full archived reference: the causal runtime continues to reject future higher-timeframe access. Do not switch the engine to noncausal execution to make the card appear runnable. |
| Forever | The full owner reference exceeds the current Pine source and live-cell constraints. The local picker never raises them. An independently authored compatible variant is a different preview case, not proof of full reference availability. |

Checks: six pure Dart intake cases (including the existing owner-local AHV10
and Fractal fixtures, with no contents exported), plus a real Linux Flutter
engine smoke mounting three cards, checking labels and invoking each selection
callback without an automatic choice. Synthetic Flutter test coverage is
retained in the suite. No APK or new handset acceptance was run.

## Stage51: local intake and the live-state boundary

Intake now rejects duplicate supplemental durations (e.g. `1` and `60S` for
the same instrument) and overlapping sealed bars before clipping the visible
prefix. The app-owned picker copy is read boundedly under the existing 12 MiB
limit, parsed exactly once, and deleted on success and rejection. The source
document and source contents must not be mutated, logged or persisted.
If the v2 supplemental-feed worker returns a typed Pine logical-cell error
for the selected script, the preview now reports that limit and leaves the previous chart unchanged. A truncated
graph census is never presented as a complete graph or as RSS/PSS.

The current Foreground logical-cell cap is **100,000**, not an estimate of
physical memory or a per-root partition. Prior local receipts found an
exclusive 100,017-cell FVG root at the first crossing and 185,017 cells
later. Distributing a snapshot over processes, packing references better,
or making frames smaller does not reduce that logical count. A safe
production candidate would need a semantics-preserving state reduction,
proved by identical historical and Replay outputs with the original source,
or an explicitly approved resource-policy decision. An isolated worker
does not itself make an over-budget root admissible. The current build
does not claim successful full owner-reference runs for any of the three
cards. The synthetic quota test uses eleven disjoint 10,000-element arrays;
it is not a Forever source or reference run.

## Isolated interactive Replay: sealed companion feeds

The existing embedded Replay worker can now use an owner-local fixture's
fixed, aligned companion feeds. Interactive seeking uses the existing
4,096 chart-row limit and wire limits, preserves the full input session,
and refuses overlaps, normalized duplicate intervals and companion bars
past the session horizon. One synthetic companion strategy makes a fill
only when its companion closes; a rewind removes that fill marker, and a
later companion stays unavailable until its own close. The chart paints
only the current confirmed receipt, never a historical ledger or a fill
retained from a previous cursor.

The index-preparation policy and Replay Strategy Tester remain unchanged.
This does not authorize clipped observed-session data, access to future
bars, or any full run of the original private sources.

## Exact local coverage and receipt binding

The tester reports the number of confirmed closes actually run and how many
were available in the selected file, plus admitted versus supplied companion
candles when present. It does not treat the visible 256-event prefix as the
full owner reference. In particular a companion beginning after the visible
close is not silently counted as admitted. A returned result must have the
selected script SHA and identical typed overrides, even when the code bytes
and candle timestamps are unchanged. The private publishing boundary also
matches the exact validated companion envelope and full-file counts; any
reopened or replaced envelope needs a new execution. These checks do not
change the broker, request lookahead, parsing or resource limits.
