# Forever: resource options without changing admission

## Invariants and present evidence

- Preserve the **100,000** logical-cell standard limit and the existing
  **250,000** ceiling for separately authorized host diagnostics. Do not use
  the second value in the app, raise the source limit, relabel a semantic
  input as free, or restart midway to hide reachable state.
- Keep source and reference data immutable. The reference fixture and private
  replay source are not bundled. The Stage 33 preview also has a separate
  source-size admission gate; physical-memory savings cannot clear it.
- The long reference matched **180/180** events over **10,944** bars and
  archived Replay matched **157/157**. The graph peaked at **185,017** live
  cells / **53,502** references. At bar **7,275** the entire graph exceeded
  the standard limit and the FVG root alone occupied **100,017** cells.
  Stage 33 isolated Linux execution recorded **62,976 KiB** peak RSS, not an
  Android measurement or a standard-admission result. See
  [Stage 33](../quant_lab/pine/PINE_STAGE33_EVIDENCE.md).
- Stage 29's limited forward observations did not establish dead state.
  Original functions can expose older SwingPivot timestamps and the oldest
  AnchorPivot's earlier price and swept status. Not read in this suffix is
  not enough to prune. See [Stage 29](../quant_lab/pine/PINE_STAGE29_EVIDENCE.md#forever-forward-observations-are-not-liveness-proof).

## Recommended order

1. **Qualify the existing isolated supervisor**, rather than create a special
   allowance. A standard worker must report a resource-limit failure at the
   first over-cap bar and never publish the attempted bar as a completed
   evaluation. Keep the last previously certified result, if any, scoped and
   labelled as such. Test forced exit, cancellation, replacement and reuse on
   measured physical ARM64 before promotion.
2. **Optimize representation, not charge.** Compare immutable scalar layouts,
   identity-aware arena indexing and a bounded transaction journal. A
   reachable cell still counts when represented compactly or moved to disk.
   Preserve mutable aliases, field reads and writes, rollback graph topology
   and output ordering. Measure active worker memory, checkpoint storage and
   cold build separately. Compare profiles against the unchanged interpreter
   and report comparable CPU, wall time and RSS, not a synthetic-only win.
3. **Keep approved historical evidence separate from live admission.** Only
   separately permitted diagnostics may produce bounded, provenance-pinned
   results. Report 180/180 and 157/157 as two distinct scopes. A cached result
   never authorizes a higher live cap or a different session or symbol. Do not
   precompute future state for causal replay.
4. **Require semantic proof before reducing logical state.** Never free a
   still-reachable value based on variable name, forecast, finite suffix,
   cache tier, estimated alias count or pointer compression. A prospective
   optimization must prove language-level unobservability under future
   inputs, including rollback and reference identity. Reproducing one
   recorded output is insufficient. No such proof is established.

## Acceptance

- **Standard:** same default bound, no source override, preserved confirmed
  outputs and explicit first over-limit failure; no leaked worker, stale
  result or partial index on abort.
- **Diagnostic:** rerun both unchanged archived scopes; require exact counts,
  order, and output digests, cancellation evidence, and bounded app-independent
  Linux and ARM64 profiles with raw data kept private.
- **Device:** on an authorized physical handset measure CPU, resident and peak
  retained memory, cleanup, thermal state, scheduling, UI frame metrics and
  cancellation/reap latency with comparable repeated trials.
- **Release:** report a bounded refusal rather than advertise unrestricted
  support for that input. Changed limits, privileged execution or different
  semantics would require a separate user decision and evidence.
