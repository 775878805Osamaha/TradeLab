# Stage 11: executing 13 pinned upstream educational examples

[Awesome Claude Trading source at 4c1ddb2](https://github.com/RitOnchain/awesome-claude-trading/tree/4c1ddb2f9cc33f467e179cd5efd3461968863919)
was inspected. The code is MIT at the pinned upstream; explanatory text is
CC BY 4.0. No source code was copied into TradeLab. The runner validates exact
SHA-256 per strategy and helper, copies only the fourteen inspected source files
to a disposable directory, and invokes each upstream CLI via runpy with a clean
environment and the Linux seccomp no-network filter. Code imports, CLI and data
branches were reviewed before execution; network path, plotting and custom
strategy source are not used. NumPy 2.5.5 / pandas 3.1.2 / CPython 3.12.16.

| Scope | Executed |
|---|---|
| Strategy examples | Betting Against Beta, Crypto Trend, Dual Momentum, GTAA Trend Filter, Low Volatility, Momentum Cross Sectional, Overnight vs Intraday, Pairs Trading, Risk Parity, Short-Term Reversal, Time-Series Momentum, Turn of Month, Volatility Targeting |
| Run count | 25 invocations: 12 examples at turnover cost inputs 15 / 25 bps, plus one Overnight vs Intraday decomposition, which does not apply a costed execution model |
| Source data | Each example's pinned native `--synthetic` correlated random walks; no yfinance request, no new market provider, no out-of-sample or real market result |
| Determinism | Per-program stdout hashes and timing-free combined receipt. Two full independent process runs; combined SHA-256 `f73e427de860201c922f320ae2b7d4930ed6a9400fd9516212261f02768cae50` |

Every invocation returned a nonempty native output; all 12 cost-input pairs
changed the output digest. This is a bounded CLI and cost sensitivity exercise,
not proof of market edge, slippage modeling, robustness, financial accuracy or
successful replication of 44 papers. Example helper P&L comes from shifted
weights multiplied by close-to-close returns with turnover costs, not a
bid/ask or order-execution model. Any research candidate still requires allowed
Binance/cTrader development observations, explicit venue fee and spread,
chronological splits, full prefix causality checks and existing approval gates.
No strategy was promoted. Full paper review and six reference strategy
acceptance remain separate work.

```bash
python quant_lab/offline_research_examples_stage11.py /path/to/pinned-source
TRADELAB_AWESOME_SOURCE=/path/to/pinned-source \
python -m unittest discover -s quant_lab -p test_offline_research_examples_stage11.py -v
```
