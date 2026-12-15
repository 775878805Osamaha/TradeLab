# Verified market identity in Backtest and Replay

An admitted Binance archive keeps its raw provider, venue, ticker and digest keys unchanged. Both Pine workers now derive the same exchange-qualified chart ID from that scope: `BINANCE:BTCUSDT` for the BTCUSDT Binance example. The script can distinguish the full `syminfo.tickerid`, exchange `syminfo.prefix` and short `syminfo.ticker`. Other providers and explicit qualifications retain their existing behavior. Qualification does not mount another request feed; unmounted feeds still fail without a fallback.

The offline regression replays the same synthetic six closed Binance candles under Pine v5 and v6 in both workers, asserts identical script market identity, and checks the same simulated closed trade, net result and immutable market fingerprint. This is not a real trade, an Android limit change or validation of any private strategy.

Reference: [TradingView chart symbol information](https://www.tradingview.com/pine-script-docs/concepts/chart-information/#symbol-information).
