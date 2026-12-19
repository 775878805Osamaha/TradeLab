# Stage 11: Nautilus L1 low-volume boundary

This is a synthetic order-execution experiment, not a validation of real
exchange fills, a strategy test, or a replacement for the Pine emulator.

## Causal finding

NautilusTrader **1.231.0** is configured with an L1 market-by-price simulated
book. Under this setup `LAST` OHLC bars are converted into synthetic trade
ticks. In the verified path with a distinct close, total bar volume is
allocated to four price points; the close tick gets one quarter when volume
divides cleanly. The first simulated fill consumes that tick's quantity.
For an aggressive GTC market order with quantity still open, the L1
fallback fills the remainder one instrument price increment worse than the
last fill. Its existence does **not** depend on the separate probabilistic
slippage flag. Specifically, the BTCUSDT tick increment in this fixture is
0.01.

The installed wheel's `nautilus_trader/backtest/engine.pyx`
(SHA-256 `eb404e3558cf00ab9a13e3a1c67b05aab1d1d02647ac67409faa8350d33a1fbb`)
shows the relevant paths: `process_bar` at roughly lines 4750–4811,
`_process_trade_ticks_from_bar` at 4850–4884,
`_process_trade_bar_close` at 4931–4949,
and the IOC / exhausted L1 market book branches at 7431–7496.
`process_trade_tick` states that turning trade execution off does not
disable L1 market-state updates, only matching/maintenance from trade tick
processing itself. The tests place their market order **after** receiving
that event, so they do not claim to check already-resting orders.

| Controlled case | Native fill(s): price × quantity |
| --- | --- |
| Bar volume 1, buy, slippage probability 0 | 100.00 × 0.25; 100.01 × 0.75 |
| Change only bar volume to 2 | 100.00 × 0.50; 100.01 × 0.50 |
| Change only bar volume to 4 | 100.00 × 1.00 |
| Change volume-1 case to sell | 100.00 × 0.25; 99.99 × 0.75 |
| Enable liquidity consumption for the original isolated buy | Same two fills as original |
| Change volume-1 case to slippage probability 1 | 100.01 × 0.25; 100.02 × 0.75 |
| Change volume-4 case to slippage probability 1 | 100.01 × 1.00 |
| Change original buy to IOC | 100.00 × 0.25; outstanding 0.75 canceled |
| Disable bar execution with no other inputs | No fills; no market |
| Substitute a synthetic L1 trade tick of size 0.25 | Same two fills as original |
| Increase the trade tick to 1.00 | 100.00 × 1.00 |
| Disable trade execution for the synthetic L1 trade tick | Same two fills after the tick |
| Supply L2 depth: ask 100.01 × 0.25, next ask 100.51 × 1.00 | 100.01 × 0.25; 100.51 × 0.75 |
| Enable liquidity consumption on that L2 case | Same two L2 fills |
| Enable queue-position handling also on that L2 case | Same two L2 fills |

The L2 queue/consumption controls concern **one aggressive order**; they
do not test priority of resting orders, multiple takers consuming displayed
depth, latency, cancellation, or exchange FIFO. The second L2 price is the
injected book level, not L1's fallback. Fee and timestamp receipts retain
every fill rather than averaging the prices.

The Stage 10 two-trade comparison is reproduced as TradeLab 2 versus
Nautilus 4 fills (one split for each market order). Do not introduce these
microstructure assumptions into Pine simply to equalize that result.

## Reproduction

Using a separate environment with the pinned optional 1.231.0 wheel:

```sh
python quant_lab/nautilus_liquidity_stage11.py > liquidity.json
python -m unittest discover -s quant_lab -p test_nautilus_liquidity_stage11.py
```

The CLI blocks Python socket operations and only creates an in-process
simulated venue. No external adapter, credentials, or actual trade
execution are used. No Nautilus dependency is added to the deployment
requirements. The wheel is LGPL-3.0; the probe imports its APIs, does not
bundle the wheel, and does not copy its implementation.

### Local run

Four integration tests passed with the optional wheel. The full 15-case
JSON receipt had SHA-256
`839c5346fdd99f908eb957c029e181c64f0055e29565f88e38da63931c27c99b` on three
separate processes (0.857–1.148 s, median 0.869 s, maximum child peak RSS
355,112 KiB). Timing includes interpreter and imports on this Linux host;
it is neither an exchange-latency measurement nor a Pine benchmark.
