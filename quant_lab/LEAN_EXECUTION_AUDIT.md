# LEAN execution-model evaluation (offline only)

Scope: upstream QuantConnect LEAN commit `58c3d0e53eae4e39b51afab36c58bba6a5fdd680`, [Apache-2.0 license](https://github.com/QuantConnect/Lean/blob/58c3d0e53eae4e39b51afab36c58bba6a5fdd680/LICENSE). LEAN is not a TradeLab dependency, data provider, broker or production execution path. This review does not establish full-engine parity.

| Mechanism | Pinned source behavior | Consequence for TradeLab |
|---|---|---|
| Binance Spot model | [BinanceBrokerageModel](https://github.com/QuantConnect/Lean/blob/58c3d0e53eae4e39b51afab36c58bba6a5fdd680/Common/Brokerages/BinanceBrokerageModel.cs) inherits the [default](https://github.com/QuantConnect/Lean/blob/58c3d0e53eae4e39b51afab36c58bba6a5fdd680/Common/Brokerages/DefaultBrokerageModel.cs#L222-L245) crypto fill selection, [ImmediateFillModel](https://github.com/QuantConnect/Lean/blob/58c3d0e53eae4e39b51afab36c58bba6a5fdd680/Common/Orders/Fills/ImmediateFillModel.cs). Its default slippage model is zero. The Binance fee override is separate. | A brokerage name does not establish realistic liquidity or slippage. Compare an explicitly configured cost model. |
| Immediate sell stop | [FillModel.StopMarketFill](https://github.com/QuantConnect/Lean/blob/58c3d0e53eae4e39b51afab36c58bba6a5fdd680/Common/Orders/Fills/FillModel.cs#L347-L398) rejects stale data, requires strict low below stop, then takes the smaller of stop and current minus configured slippage. It fills all quantity. Buy is mirrored. | With stop 95, open 90, current 92 and configured slippage 0.50, the source implies 91.50, not 89.50. TradeLab paper acts on the observed bid and uses its own slippage. Do not use this model as an oracle for exact TradeLab quote execution. |
| Equity sell stop | [EquityFillModel.StopMarketFill](https://github.com/QuantConnect/Lean/blob/58c3d0e53eae4e39b51afab36c58bba6a5fdd680/Common/Orders/Fills/EquityFillModel.cs#L202-L264) takes an inclusive low crossing, chooses the adverse opening price for a gap, and subtracts configured slippage. It fills all quantity. | The same synthetic prices imply 89.50 for Equity, but that is not the default Binance Spot model. |
| Partial fill | The default stop models fill all quantity. The [custom educational market-fill example](https://github.com/QuantConnect/Lean/blob/58c3d0e53eae4e39b51afab36c58bba6a5fdd680/Algorithm.Python/CustomPartialFillModelAlgorithm.py#L46-L72) tracks remaining order quantity and emits partial fills of up to ten units; it is not an exchange-liquidity model. | True partial-fill verification needs sequenced market data and a deterministic liquidity/queue rule with trade-versus-quote policy and replay tests. A touch or OHLC bar alone cannot establish execution. |

TradeLab's current paper tests ran unchanged: 11 passed, including fee and spread arithmetic, slippage on exit, gap losses beyond the modeled stop risk, daily loss retention through UTC rollover, and restart/reconciliation. These are TradeLab tests, not LEAN engine tests.

```sh
PYTHONPATH=quant_lab python -m unittest discover -s quant_lab -p test_paper.py -v
```

No LEAN provider was enabled; Binance Spot and read-only cTrader remain the approved data scopes. No live account, order routing, policy settings, APK, or chart was changed.

## Executed isolated source-method probe

.NET SDK 10.0.405 (download SHA-512 verified against Microsoft's release manifest) compiled and ran the two **exact** pinned C# stop method bodies in a standalone console harness. The harness supplied fixture market bars/time, exchange status and slippage; it did not exercise LEAN's subscription system, exchange hours, brokerage/account lifecycle or partial-fill execution.

Eight assertions passed:

- Adverse gap with 0.50 configured slippage: Immediate 91.50 versus Equity 89.50, both for all three units.
- Same gap without slippage: Immediate 92.00 versus Equity 90.00.
- Exact threshold touch: Immediate no fill, Equity at 95.00.
- Data ending at the order timestamp: neither model fills.

These fixtures are for execution semantics, not strategy performance. The Equity stale input was filtered by the fixture helper reflecting the upstream stale-trade-bar rule; it is not independent proof of LEAN's cache or subscription behavior.
