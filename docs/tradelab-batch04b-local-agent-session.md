# Batch 04B: owner-local Quant Desk session runtime

`python quant_lab/desk_agent_session.py --root <owner-local-lab> run <pinned-development-intent-sha>`
opens an existing development intent and dispatches the ten operational aliases through the same
canonical Quant Desk role registry. Use `read <session-sha>` to reopen its decision trail, or
`run <intent-sha> --resume <session-sha>` to resume a cancelled or interrupted session without
re-reading source artifacts or changing input fingerprints. The Python API accepts original
Solana captures plus independently retained capture/review pins through the existing on-chain
verification contract. It does not accept user-authored opinions.

- SCOUT profiles admitted closed OHLCV; it does not infer order flow from candles.
- SIGNAL and EXIT reuse an already completed Pine development report and are blocked without one.
  EXIT gives historical stress observations, not an order or a broker stop.
- RUG and WHALE pass through findings of the existing pinned capture reader, with separate
  Solana evidence scope. These findings are never attached to a Binance symbol identity.
- SHILL is blocked until an admitted news/sentiment source exists.
- SNIPER can propose independent research when a historical closed trade is witnessed.
  RISK records the research promotion veto; CHIEF records competing positions and cannot override.
  The application execution-risk engine remains the authoritative execution gate, not this worker.
- JOURNAL persists data and strategy fingerprints, dependency artifacts, opinions and a decision
  without producing tickets, execution grants, orders or simulated fills.

A scoped owner-local worker lease excludes concurrent lab runs. A dependency round dispatches at
most four pure local evaluators concurrently. Only the supervising thread can publish complete
rounds to SQLite; cancellation and deadline discard unfinished rounds. Bounded pure evaluators do
not perform I/O; the deadline is cooperative for initial immutable source reads, not a guarantee
of interrupting blocked system calls. Retries skip rounds already committed. Corrupt/mismatched
references are rejected. Content hashes track local integrity and are not remote attestations.
Session limits: 256 immutable sessions, 32 KiB per artifact, deadline up to 60 seconds.

There is no provider inference, live data connection, Android UI, independent outside-sample
validation, Holdout access or paper/live order access in this runtime. Backtests and optional
on-chain fixture tests are explicitly development/test evidence, not live market confirmation.
