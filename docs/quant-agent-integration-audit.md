# Quant Lab: source audit and first integration gate

Scope: TradeLab development research, installed Preview unmodified. No external
source is vendored, installed or executed by this change.

| Source | Pinned commit | Declared release | Verified license blob | Upstream CI |
| --- | --- | --- | --- | --- |
| [Grok-Bot-Trader](https://github.com/roan-maverick/Grok-Bot-Trader/commit/09f091cd28354f2b07b30cc297012f510c844bae) | `09f091cd28354f2b07b30cc297012f510c844bae` | 0.1.0 | MIT © 2026 roan-maverick, `da7433be6373ebbdc123fb1c7d2a0eb1decc1eeb` | [46649029289](https://github.com/roan-maverick/Grok-Bot-Trader/actions/runs/46649029289) |
| [AI Trading Strategy Agents](https://github.com/roan-maverick/ai-trading-strategy-agents/commit/545c1767c5605ab9bc8cdde696065fae2785a0cc) | `545c1767c5605ab9bc8cdde696065fae2785a0cc` | 0.1.0 | MIT © 2026 roan-maverick, same license blob | [45977872803](https://github.com/roan-maverick/ai-trading-strategy-agents/actions/runs/45977872803) |
| B consumed by A | [`9b44a6b706c4d45548af145da7227f179a4f35d8`](https://github.com/roan-maverick/ai-trading-strategy-agents/commit/9b44a6b706c4d45548af145da7227f179a4f35d8) | 0.1.0 | MIT © 2026 roan-maverick | not independently qualified |

The [A dependency declaration](https://github.com/roan-maverick/Grok-Bot-Trader/blob/09f091cd28354f2b07b30cc297012f510c844bae/pyproject.toml) pins B with its Yahoo extra. Its
researcher delegates to B, so there is one research lineage, not two independent
engines. Both target Python 3.10+ and use Hatchling and lower-bound dependency
constraints (including NumPy, HTTPX, Pydantic, Typer, Rich and PyYAML); B also
declares Polars and Numba, plus optional data, dashboard and developer tools.
A version label is not a complete dependency lock or a security assurance.
Full Git tree hashes, transitive release/lock/notice inventory and complete
source-review coverage are **not yet verified**. The above GitHub workflow
results are upstream evidence, not tests run by TradeLab. No dependency is
admitted. If a later qualified slice copies or substantially derives source,
preserve the applicable full MIT notice and review transitive licenses.

### Reuse decisions

- **Reject wholesale import.** A's desk orchestration does not make a failed
  risk step a deterministic execution veto; its optional network paper broker
  neither belongs in the app's execution boundary nor supplies independently
  attested fill evidence. Offline model default is not offline market data.
  Do not import shell/setup/daemon, credential handling, broker clients or
  dashboard exposure.
- **Adapt a design pattern, not a runtime.** B's constrained DSL and prefix
  tests are useful patterns for a future hypothesis schema. Its evaluator
  lacks Pine state, true multi-context execution and equivalence to TradeLab's
  broker. Its fixed OOS scoring and segmented stability are not re-optimized
  walk-forward or independent final validation. Keep Holdout inaccessible.
- No external strategy, score, claimed return, volume estimate, fill or
  position is imported. The future perpetual-breakout experiment requires
  qualified contracts, precise fees/funding/slippage/filters and synthetic
  ledger qualification; Spot is not a substitute.

### Integration map

| Requested layer | Existing seam | Next qualification |
| --- | --- | --- |
| Chief of Staff / scheduler | `desk_runtime.py`, `jobs.py`, `local_worker.py`, `scheduler.py` | Explicit seven-role projection over the current queues; lease-bound transitions and recovery without rendering fake worker status |
| Data and scouts | `market_data.py`, `history_engine/`, existing chart providers | Pin qualified UTC OHLCV; tape-only order flow and explicit missing data |
| Research / screening | `research_families.py`, `vectorbt_screen.py`, `freqtrade_parity.py` | Immutable trial identity and true result receipts; native Pine stays authoritative |
| Independent validation | `research_walkforward_stage14.py` | Frozen candidate, separate development validations, real attempt log; no final Holdout access |
| Portfolio / risk / execution | `desk_portfolio.py`, `paper.py`, existing app simulation | Isolate final risk veto at fill boundary and durable kill switch; disabled by default |
| Deep Backtest / Replay / UI | Existing Android archive, FFI/JNI/CPython, chart and Quant Lab | Use actual receipts and worker controls; enforce existing caps; no Android result claimed from Linux |

### First Phase 1 slice

`LocalLab.strategy_registry()` opens a durable DRAFT registry in the existing
owner-only workspace/SQLite queue; it does not start a worker. Freeze records
the exact Pine v5/v6 bytes by content hash, author, engine label, canonical
bounded parameters, and optimistic parent. Repeating the same input is
idempotent; competing edits cannot both advance the same parent. Reading
verifies metadata integrity and uses the existing artifact verifier for source.
The declared engine label is not an execution or validation receipt. There is
no promotion, model, trading, Holdout, new scheduler or Android UI in this slice.
