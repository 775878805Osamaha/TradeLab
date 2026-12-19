# TradeLab Quant Desk · 04B engineering register

Baseline `cc3daab3a15c04746b0c79a3aa3d256aef37728f` on
`integration/ai-quant-lab`. Preserve
[04](QUANT_DESK_BATCH_04.md) and the previous Chart/Pine registers.

## Scope and evidence

- **Global stop in the supported Flutter Preview:** Desk, chart's manual
  simulator, and any other opening into the production Flutter paper ledger
  share one durable SQLite gate. It is checked at commit, not at dialog opening.
  Public ledger inserts cannot mint an opening. Reviewed Desk tickets remain
  scoped, expiring, and revision-bound. Authenticated market observations are
  not authority to execute. User-confirmed risk reductions remain possible when
  opening is halted. Desk daily-loss or drawdown breaches latch the same stop
  and append a reason in the audit. Re-enabling the switch does not override
  the Desk risk verdict.
- **Application boundary:** full historical Replay/Pine remain isolated.
  The standalone legacy Compose application uses a different package, Room
  database, manual chart and paper repository; this migration does not change
  that separate application. No native Flutter bridge opens a position.
- **Marked portfolio and limits:** visible guest portfolio values include local
  cash, realized and unrealized P&L, equity, marked gross exposure, and observed
  cashflow-adjusted high-water drawdown. Marks use fresh official public
  Binance quote observations at the executable side; recorded opening fees
  count in unrealized value, hypothetical closing fees do not. Missing/stale
  observations suppress equity and exposure and veto Desk entries needing the
  missing data. On Desk review and commit, risk rechecks marks and conservative
  cash, exposure and risk sizing. A recorded manual gain cannot raise limits
  above net virtual deposits. This is not a historical NAV series or qualified
  correlation model.
- **Paper ledger:** qualify an owner-driven reduction against a fresh L1 bid
  and displayed-size cap; allocate entry and exit fees proportionally,
  reconcile the remainder and persist an idempotent operation receipt in the
  same transaction. The remainder stays attached to the same ticket. This is
  not a generic queue or exchange partial-fill simulator. An owner-initiated,
  fresh-quote break-even stop can only tighten the position, is audited, and
  does not schedule exit checks. Ticket and audit cursors provide bounded pages
  while retaining entries. The risk evaluator keeps its explicit ledger
  capacity bound instead of silently dropping old data.
- **Owner-local research:** run a Pine research journey on one immutable
  development intent, with ten dispatched role slots, bounded parallel stages,
  evidence/rejections, a recorded Chief decision, cancellable resumable
  checkpoints and journal re-open across processes. A role can be explicitly
  blocked rather than impersonated. News and missing/mismatched on-chain
  sources are not fabricated. This is a local Python CLI, not an Android
  model-driven workflow, and provides no execution authorization.
- **Separate three-arm comparison:** one Pine fixed-strategy ablation on the
  same immutable tape, identical fees and forward period; fixed baseline,
  one deterministic training researcher, and deterministic multiple opinions/
  veto/resolution. Test future perturbations and use an embargo; no Holdout
  access. The full-development session's opinions are not used as training
  input to the ablation. No Qualifying/real orders follow.
- **Providers:** explicit opt-in adapters for OpenAI, Grok, Claude, Gemini,
  DeepSeek, Qwen and local Ollama, loopback/configuration/contract tests,
  bounded responses and persisted token reservations. No external inference
  or billing used by this batch; no local model runtime or usable credentials
  were available. No Agents SDK or Flutter provider-manager claim.

## Remaining acceptance

- Native Flutter research transport, blended news/funding/order-flow provenance
  for all roles, actual model calls and app provider controls are not verified.
- Full order lifecycle, trailing/continuous monitoring, general qualified fill
  and slippage simulation, and correlation stress control remain. The older
  manual simulator shares global halt and quote lease; the Desk portfolio and
  per-ticket risk limits are not claimed for all legacy calculations.
- QuantStats / VectorBT / Freqtrade same-tape external comparators are not
  present in this delivery.
- Linux app-test recordings use labeled fixture data; no APK, physical Android
  or Samsung validation. No live trading, broker authorization, `main`
  merge, automatic work scheduling, or start of Batch 05.
