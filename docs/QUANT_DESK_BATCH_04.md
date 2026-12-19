# TradeLab Quant Desk — Batch 04

Base: `7c1dc5d880e0407e6549525ace2cb211c7a3b6c7`. Keep
`ADVANCED_PINE_RESEARCH_WORKFLOW.md` as a separate outstanding register.

## Implemented and tested locally

- A distinct owner-driven, cash-only **paper** pilot in the existing bilingual Quant
  Desk, backed by the existing local guest SQLite paper book. No wallet, account,
  live-order client, remote provider dependency or unattended execution. The
  emergency stop starts on, persists across relaunch and governs **new Desk
  positions**; it is not a global switch for the legacy manual paper sheet.
- An opaque, same-instance review from the actual read-only Binance Spot L1
  adapter is required. Review pins the policy version, time, book and local
  portfolio revision. The SQLite transaction rechecks scope, quote age and drift,
  stop/target, spread, observed top-of-book liquidity, exposure, concentration,
  balance, closed-trade daily loss and realized drawdown before writing a position.
  A duplicate ticket returns its original terminal result. Concurrent distinct
  proposals cannot both rely on the same stale account revision after a write.
  A reviewed-but-unsubmitted ticket is restored as history only; it cannot be
  committed by a new app session or minted from a research report or a checksum.
- Fund the guest *simulation* ledger locally, select BTCUSDT or ETHUSDT, request
  review, then expressly confirm a paper position. It opens at the verified ask
  and an explicit exit check uses the observed bid when stop or target is crossed.
  Fixed simulated fees are 0.10% per fill. Book observation uses validated Binance
  public HTTP Date, not an exchange event timestamp. It is not a promise of depth,
  stop price, fill speed or price parity with a broker. Missing volume is not
  treated as available liquidity.
- Decisions, portfolio writes and audit events share the transaction. Position
  exit under the stop or target is allowed while new Desk entries are halted.
  Existing owner-initiated close reconciles a Desk position with the same diary.
  Separate SQLite connections preserve Chart access while closing/reopening Desk.
  Do not claim all existing paper features are globally vetoed by the Desk policy.
- RUG and WHALE evidence is combined inside the existing owner-local Quant role
  system, with a deterministic Chief decision projection and JOURNAL record
  projection, address redaction and explicit missing evidence. Observed active
  authority can disqualify the research profile. A disabled authority is not an
  assurance of safety. Reviewed capture fixtures are not proof of live scanning.
- An explicitly requested local hypothesis can reuse verified Market Scout
  evidence, the existing role runtime, and a persistent immutable research
  receipt. The bounded router admits only a narrow structured proposal, with
  reserved budgets and provider failover contracts verified using test doubles.
  Actual local run uses a **deterministic baseline**, not a language model.
  All earlier research tickets remain non-executable.

## Not accepted as complete

| Scope | Status and remaining evidence |
| --- | --- |
| Ten autonomous operational roles / debate / provider orchestration | PARTIAL: verified above as research roles/projections. No live model execution or full ten-role dispatch. No OpenAI Agents SDK runtime or remote provider validated, no OpenAI/Grok/Claude/Gemini/DeepSeek/Qwen credentials used. No persistent cost budget across providers. |
| End-to-end market intelligence → agent debate → simulator | PARTIAL: local CLI research and the owner-confirmed mobile paper route are both real, but deliberately separate. No unqualified historical receipt or model/agent output can execute a Desk trade. No full joined journey, order-flow network scanner, on-chain mainnet validation, funding or open interest qualification. |
| Paper and risk | PARTIAL: no automatic monitor, short, leverage, independent correlation gate, slippage model beyond observed crossing, partial fills or partial exits, trailing stop, break-even, portfolio mark-to-market, independent data/strategy certification. Single full simulated fill or no fill only. |
| Replay and comparisons | PARTIAL: no new same-data comparison of zero/one/multiple agents in QuantStats, VectorBT and Freqtrade, or live future-aware model claims. Existing research stays read-only. |
| UI | PARTIAL: bilingual existing Desk now has a real local paper route, open and closed ticket details, refusal and re-open; not all requested control screens. No physical Samsung/Android test or APK. |
