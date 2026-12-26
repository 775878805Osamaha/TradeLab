# Quant Desk 04C — app-to-research product integration

## Qualified boundary

The existing Flutter preview shell has a Linux-only, opt-in **Run agents from archive** path in Quant Desk. The host config pins a local signed Binance Spot archive, Pine workspace and private working directory. The UI admits the mount, lets the user select an existing Pine strategy and adjust its UTC range, and sends the bounded request over NDJSON to the existing CPython research journey. No CLI operation, candle CSV or JSON paste is part of the user flow. The host configuration itself is prepared out of band; this is not an Android provisioning path.

The worker validates the archive with the existing sealed-history code, extracts only the selected 400–2,400 complete candles, and reuses the development-intent evaluator and agent orchestrator. It does not open Holdout. The app reads the original Pine run, role checkpoints and a separate deterministic three-policy comparison and shows what did not run. SQLite retains completed stage artifacts; reopening the app route reads the same job without rerunning it. Scope, code, and archive identity must match. On interrupted jobs, explicit resume can restart an incomplete phase using persisted checkpoints. This is bounded local foreground-owned execution, not an always-on service.

The role timeline displays all ten slots. In the plain Binance Spot route, seven deterministic roles can analyze the admitted material; RUG/WHALE/SHILL are blocked without separate verified sources. RISK in this research journey can veto; its evidence does not become authority in the simulation ledger. The charts and richer curves already available in the saved Pine backtest route are separate from this comparison, which currently retains summaries only. The comparison is a fixed-strategy development split, not independent validation of the selected script, full rolling Walk-Forward, or cross-engine execution.

The Paper Desk independently exposes the existing fee-aware break-even operation after a new explicit confirmation, a fresh quote, the visible stop and a current ledger revision. It updates the local journal and supports safe reduction while halted without opening a position. A changed revision or stale intent is rejected. This is not continuous trailing, a guarantee of a fill price, or a broker order. No real trading or broker permission changes are included.

The model-provider page can inspect the fixed loopback Ollama model index without inference and displays blocked remote providers explicitly. It does not provision API keys, route requests to providers, create payment, or show a successful model execution.

## Reproduction

- Linux app / synthetic archive: `bash flutter_app/tool/engineering_preview/verify_quant_desk_bridge.sh` from the repository root, with Flutter dependencies resolved. The same app route is used with an explicitly host-attributed archive for the separately captured public-data run.
- Python worker and projection: `PYTHONDONTWRITEBYTECODE=1 PYTHONPATH=quant_lab python -m unittest discover -s quant_lab -p 'test_desk*.py' -v`.
- Paper and model Flutter tests: `cd flutter_app && flutter test test/paper_desk_execution_test.dart test/paper_desk_position_ops_test.dart test/preview34_quant_paper_desk_test.dart test/preview34_quant_model_providers_test.dart`.

## Not qualified

- Android native path is blocked: the current packaged CPython runtime omits `_sqlite3`; the existing FFI/JNI/Binder path remains intact and was not asserted to run this research bridge. No APK or Samsung test is implied. Linux uses a separate child process, not Android Binder.
- No actual language-model inference, OpenAI Agents SDK execution, external credentials, provider failover from Flutter, or active On-chain/news intake for this UI path.
- No QuantStats, VectorBT or Freqtrade execution in this route; no Monte Carlo, portfolio correlation, continuously monitored exits or generic partial-fill matcher in this batch. Null / unavailable stays unavailable.
- Paper simulations remain deliberately separate from research artifacts and real accounts. cTrader stays unchanged and read-only.
