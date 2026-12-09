# TradeLab AI Quant Lab — phase 1

Isolated, dependency-free research prototype, inspired by Grok-Bot-Trader
(https://github.com/roan-maverick/Grok-Bot-Trader) and the Freqtrade/VectorBT
research workflow. No upstream code copied or external packages installed.
No real orders, broker credentials, background process, or Flutter changes.

## Run (Python 3.10+)
```sh
cd quant_lab
python -m unittest -v
python lab.py /path/to/ohlcv.csv --output run-001.json
```

CSV schema: timestamp,open,close,volume. Timestamp ISO 8601 with UTC offset,
strictly ascending; continuous evenly spaced bars, at least 500. Reject gaps
rather than silently fill. Session-based cTrader data requires a separate
session-aware adapter; Binance/cTrader provenance is not inferred from CSV.
Use genuinely untouched historical data. Output is an immutable-by-convention
new file, not a live account.

## Roles
- Chief: CLI and structured report.
- Scout: train-partition market statistics.
- Researcher: 800 moving-average parameter variants, not 800 independent ideas.
- Judge/Validator: chronological validation; 1.5x costs; worst available week.
- Portfolio: picks at most one candidate before final holdout.
- Risk: fixed simulation policy, daily close/open loss check, no leverage.
- Execution: next-open simulation only; final liquidation at last close.

The 60/20/20 split is single-run only; reusing the same holdout compromises
independence. Use a new untouched test period for every further research round.
The report never approves live trading. A candidate may be eligible for later
paper review only, not automatic deployment. The worst-week check is a limited
stress proxy, not a full crash scenario. Fees and slippage are assumptions,
not exchange-specific measurements. Stop thresholds cannot guarantee fills.
Position fraction is exposure, not defined risk at a stop. Daily loss uses UTC.
No shorts, LLM agents, news/basis strategies, true paper execution, Pine parity,
real-data download, scheduling, portfolio correlations or Freqtrade/VectorBT
adapters yet.

## Next milestones
1. Data provenance and session-aware cTrader/Binance adapters; immutable hashes.
2. Cross-check fills against Freqtrade/VectorBT and TradeLab Pine fixtures.
3. Walk-forward, multiple-testing controls, sealed holdout service, crash sets.
4. Paper broker and durable kill switch, append-only audit and reconciliation.
5. Independent risk service; nightly scheduling; Arabic report; read-only UI.
Only after verified tests and human review.
