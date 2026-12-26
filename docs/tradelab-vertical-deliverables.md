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

## Local validation workbench

Use only an already admitted development intent and approved local artifacts.
The three flows answer different questions; a report from one does not satisfy
the gates of another.

| Flow | Actual output and boundary |
|---|---|
| `python quant_lab/intent_walkforward.py --root OWNER_LOCAL run EXPERIMENT_SHA256` | Refit the existing fixed research catalog on each rolling training window and evaluate the frozen winner on the next window after its embargo. Compare the frozen first-fold choice and the declared cost scenarios. This tests the catalog, **not** the Pine script attached to the intent. Replace `run` with `read` to read and verify the stored receipt without reopening data or refitting. |
| `python quant_lab/prospective_plan.py --root OWNER_LOCAL freeze EXPERIMENT_SHA256 START END` | Freeze an exact, not-yet-elapsed public-test window under the local clock, with UTC epoch-millisecond boundaries. The separate `evaluate EXPERIMENT_SHA256 CSV MANIFEST` command accepts only the pinned source/window after elapsed time and executes the original Pine engine; `read EXPERIMENT_SHA256` reads stored evidence. This is not an independently timestamped or sealed Holdout. |
| `python quant_lab/desk_portfolio.py --study-bars STUDY_BARS --output NEW.json --source CSV MANIFEST DATA_SHA MANIFEST_SHA --source CSV MANIFEST DATA_SHA MANIFEST_SHA` | Produce a fixed equal-weight comparison on 2–8 synchronized development-only inputs with aggregate drawdown, return, volatility, and training correlation. Sleeve simulator costs are included but portfolio rebalance costs are not; this is a baseline, not an allocator or a risk approval. The command will not overwrite an existing report. |

All three outputs remain local research evidence. They open no protected
Holdout, confer no automated-paper or live permissions, and do not advance a
strategy's qualification. Use synthetic fixtures for CI; do not commit raw
strategy code, candles, receipts with private data or credentials.
