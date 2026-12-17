# TradeLab: integrated engineering deliverables

A deliverable is accepted only when its actual data path, integration, error
handling, persistence requirements and acceptance tests all agree. A passing
unit test is not Android or TradingView parity. Integration CI must pass both
functional Flutter jobs and the Python, rendered evidence and gateway checks.
An Android claim requires evidence from the authorized device, separately.

## Current packages

| Package | Connected acceptance path | Explicitly outside this package |
|---|---|---|
| Development strategy evidence | Frozen development intent → the Pine compiler → original backtest engine on the bounded local Binance Spot development slice → immutable receipt → explicit Quant Lab import and secure local viewing. Reopen the same result without executing again. Test rejected compilation, rejected engine results, changed inputs, altered digest and status consistency. | Autonomous workers, independent validation, portfolio qualification, paper permission and order submission. An imported checksum detects altered bytes, not authorship, source authenticity or independent judgment. |
| Drawing recovery | Open the object workspace → inspect two scoped storage slots → explicitly save or restore with exact anchors and styles under existing data and capacity rules → undo the restore without rewriting the original record. Verify empty, corrupt/stale or mismatched data cannot replace an active drawing set. | Cross-account transfers, exporting strategy data, new tool-family completeness, exact Android parity. |
| Replay at a confirmed cutoff | Choose an aligned UTC close in the admitted source → play through the real Replay driver → pause at that exact confirmed close → show reached state → explicitly clear or change the target; verify gaps, stale results and replacement of the driver cannot cause overshoot. | Real or automatically submitted orders; the playback target is session-local, unlike a saved Replay checkpoint. |

## Verifying the strategy evidence package

`python scripts/check_quant_intent_roundtrip.py --dart /path/to/dart` exercises
the real local CLI twice and passes its exact envelope to the same Dart parser
used in the Flutter route. Provide an existing Flutter `--packages` configuration
when the package resolution is not in the checkout. The harness uses a
synthetic development fixture and verifies nonzero simulated fills, identical
receipt bytes after reopen and rejection of altered or privilege-bearing
imports. It does not test Flutter rendering or persistence by itself.

The commands `backtest-intent EXPERIMENT_SHA256` and
`read-backtest EXPERIMENT_SHA256` run through the existing owner-only
`quant_lab/local_worker.py --root OWNER_LOCAL_DIRECTORY` interface. The first
command requires an existing frozen strategy revision and a verified,
recorded development intent. The second reads an existing result; it does
not run the compiler or engine. On Android, the report action explicitly
imports the envelope. It does not start or contact the local Python process.
Store and display only the bounded receipt, not the Pine source or candle rows.

## Next integrated gates

- Independent validation must be a separate authority using immutable inputs
  and genuine train-only refit with isolated evaluation. It must produce
  separate evidence before any promotion.
- Seven-agent work must demonstrate the actual allowed jobs, inter-agent
  handoffs, persistence, caps, cancellation and clear rejection, not a
  projected list of roles or permission names.
- Portfolio/risk and simulated paper routes remain gated. cTrader remains
  read-only; no authorization request, credential reuse or hosting change
  is part of these packages.
- Keep the wider chart, drawing, generic Pine, multi-timeframe confluence,
  history and Replay acceptance lanes open until their independent gates
  are met. No protected Holdout, preview build or main-branch merge.
