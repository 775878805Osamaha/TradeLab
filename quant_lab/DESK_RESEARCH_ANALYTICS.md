# Batch 04C Desk analytics boundary

The application worker projects an already verified, persisted
`desk_agent_journey` receipt with `desk_research_analytics.project`.
The projection never runs an engine, issues an approval, creates an order,
or grants access to a different dataset. The worker still owns receipt
admission; this presentation contract is not an independent trust root.
Pending sessions emit no research results.

The three ordered forward rows use the same frozen market tape, split,
fees, slippage, sizing and execution semantics. These are three deterministic
policies applied to a fixed Pine research script, not three broker engines,
not evaluation of the user's selected strategy, and not a language-model
experiment. The separate Pine report executes the user-selected strategy.
A null window denotes abstention, not a successful strategy with zero loss.
The training/embargo/forward split is one bounded development split, not
rolling walk-forward validation or approval to open the protected holdout.

The report labels whether each engine actually ran. QuantStats, VectorBT
and Freqtrade are not invoked by this projection. Neither point-in-time
P&L curves, Sharpe/Sortino nor complete trade-ledger metrics can be
reconstructed from the immutable aggregate receipt; they remain explicitly
unavailable. Configured cost parameters are displayed as terms, not claimed
as the aggregate fees incurred. There is no cross-engine parity or proven
profitable edge.

## Public-data verification

Optional archive test: [January 2025 Binance Spot BTCUSDT hourly archive](
https://data.binance.vision/data/spot/monthly/klines/BTCUSDT/1h/BTCUSDT-1h-2025-01.zip),
ZIP SHA-256 `e7f2aaa5396a8062a57ab29ce9fab2d76b2c84ec58815d4ab7b3fe16f78c7118`
(independently pinned and matched the venue sidecar). No market files or
sealing keys are checked into the repository. The ZIP contains 744 consecutive
closed 1h candles: indices [0,446) training, [446,451) embargo and [451,744)
forward. No Holdout was read. Fixed 1-unit gross notional exceeds the
test capital during the BTC probe, so these quantities are evidence of
historical tape/strategy execution, not cash-constrained spot behavior.

    cd quant_lab
    TRADELAB_04C_PUBLIC_ARCHIVE=/path/to/BTCUSDT-1h-2025-01.zip \
      python -m unittest -v test_desk_research_analytics

The four default tests do not need networking. The optional fifth performs
the real-source development journey and verifies the exact projection after
reopening the persisted report. The same archive was independently sealed
with an ephemeral fixture key and mounted into the Linux application worker:
catalog → start → completed → close → reopen reproduced the report.
This is Linux host-attributed archive evidence, not an Android device test.
