# AHV10 — Quant Lab robustness research (3-minute target)

Owner requested Deep Backtesting, Monte Carlo and Walk-Forward with all trading
costs for AHV10. The latest screenshot reports 22.09%, 283 closed trades, 71.38%
win rate and 2.22% drawdown. The owner confirmed the **3-minute timeframe**.
The asset, venue, precise UTC window, actual Pine revision, inputs, account terms
and fill export for that screenshot are not yet confirmed. Screenshot figures are
reference values only, never engine test results.

## Existing capabilities and constraints at d456946 (04D)

- `history_engine/backtest.py` is the existing partitioned Pine deep evaluator.
  It admits continuous closed UTC candles; the public equity sample count is
  limited to 256 and recent closes to 24. These sampled results are insufficient
  for a full-ledger or full-equity bootstrap.
- `ahv10_acceptance.py` already reuses PineRuntime with explicit higher and
  secondary symbol feeds; it checks immutable original evidence and records full
  state, fills, closes and margin events. Its pinned evidence is GOLD 1h, NOT
  the owner's current 3m experiment. No private source/fixtures go to Git.
- `research_walkforward_stage14.py` evaluates a fixed family catalog and
  `intent_walkforward.py` explicitly says it does not execute the intent
  strategy. This is not evidence of AHV10 walk-forward execution.
- `pine_strategy.StrategyConfig` specifically rejects nonzero commission or
  slippage when diagnostic equity sizing or experimental margin is enabled.
  Removing these gates without implementing and testing fee-aware broker
  invariants would create misleading results. No existing runtime is changed.
- Batch 04D adds a source-gated Android transport and native SQLite payload,
  not yet proven on Samsung. Its cash-constrained Spot comparison executes a
  distinct fixed Pine signal with fee-inclusive sizing, training-only
  reselections and descriptive bootstrap; it explicitly cannot short or borrow.
  Reuse these concepts and the native bridge, but do not report the Spot
  prototype as AHV10 or duplicate it. AHV10 multi-feed data needs separate
  admission and actual cost-aware margin support.

## This additive backend prototype

`quant_lab/ahv10_robustness.py` provides:
1. Historical frozen-fill sensitivity with explicitly supplied commission,
   spread (half full spread per fill), slippage, and signed carry costs at
   recorded bar times. Original zero-fee realized and mark-to-market totals are
   reconciled; the output includes each cost and end-of-bar drawdown. Carry
   schedule must be supplied explicitly; an empty schedule asserts none.
   Existing actual margin events are counted; stressed margin events remain
   unavailable. This is NOT a rerun: changes to costs may change sizing, orders,
   fills, and liquidation. Only the original admitted replay may supply inputs;
   no claim is made that arbitrary externally submitted receipts are complete.
2. Deterministic bounded moving-block bootstrap on full bar-close equity
   returns after declared frozen-fill charges, with p5/p50/p95 return and
   maximum drawdown, and share of sampled paths losing money. These are
   conditional resampling statistics, not probabilities of future performance.
3. Non-overlapping chronological rolling or anchored validation window planner
   with embargo. It is explicitly marked **planned_not_executed**.
4. An opt-in Python function reusing the existing pinned private acceptance
   replay, without copying its original source or fixtures. No mobile route
   or real 3m result is claimed. Unit witnesses are synthetic.

## Required product integration and acceptance

- [ ] Admit actual Pine source revision and full exact parameter mapping in
  the existing registry (including confirmation timeframe and all symbols
  requested by the script); record SHA-256 and data identity. Confirm market,
  venue, timezone, contract point value, tick size, lot step, dates & session hours.
- [ ] Use the existing paged deep evaluator or qualified full-context native
  evaluator for 3m, 1m/5m/15m only on separately admitted feeds. Preserve
  original signal logic, support completed higher-timeframe series, forbid
  future information, test prefix invariance and session data gaps. Distinguish
  on-close parity from conservative next-executable-tick tests.
- [ ] Implement fee-aware margin + equity-percent sizing in the existing
  broker, reconcile fill fees, spread, adverse slippage, quantity rounding,
  min notional, financing/funding/borrow/swap and actual margin requirements
  as applicable at the chosen venue. Provide separate gross/net equity,
  unrealized P&L, full fills and close ledger, and forced liquidation detail;
  mark costs unavailable if historical evidence is absent. Do not disable
  margin to hide liquidation. Stress realistic 1x/1.5x/2x cost assumptions.
- [ ] Run fixed-source AHV10 walk-forward folds on chronological development
  data, then separately untouched OOS. Pre-register inputs, score and
  train/validation length; embargo adequate for warm-up/holding period;
  no training exposure crosses scoring boundary. Optimize on train only
  if parameter search is approved; enumerate all trials, freeze decisions,
  compare unretuned baseline, and never tune using held-out returns.
- [ ] Run reproducible block-bootstrap Monte Carlo on full **net** unsampled
  bar returns from actual cost-aware execution. Show block lengths and
  sensitivity, drawdown tails, loss-path frequency, assumptions and cost
  break-even. Never infer independent outcomes from overlapping positions.
- [ ] Report return, drawdown (close and intrabar separately), profit factor,
  expectancy, win rate, Sharpe/Sortino (annualization and autocorrelation-aware
  inference), costs, liquidations, coverage, long/short and equity curves.
  When optimizing, quantify multiple-testing/overfit risk and trial count.
- [ ] Integrate into existing Quant Desk with Arabic/English and light/dark:
  strategy, market, range, fee settings, deep test/MC/WF, progress, resume,
  cancel, persisted verified report, compare original vs cost-aware net.
  Reuse bounded native research bridge and storage qualified by 04D.
- [ ] Prove full run and reopening on Samsung Android 13 ARM64. UI path
  must not require CLI/JSON paste. No live orders, no real funds, no paid
  service, no main merge, no APK build in this work item.

All metrics are research diagnostics, not investment advice or authorization
to trade. Private acceptance data and results remain outside Git.
