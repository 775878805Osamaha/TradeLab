# Research-only execution, source integrity and knowledge batch

Base `87719326ac2bed99b6e3a25cc8a7717f19283c85`. No new production
dependency, credential, order route, policy change, APK or native chart change.

- **NautilusTrader 1.231.0** actually ran in an isolated environment on
  synthetic spot quotes/L2 depth. Fixed fixture seed gave market buy
  2000.10 without slippage and 2000.11 with one adverse tick, not bps.
  A 0.03 ETH limit executed as three 0.01 partials. A fixed sell stop at
  95 filled on the first available bid 91 after a gap. An order of 0.02 at
  that bid was refused below the fixture's 10 USDT minimum. These are
  executable examples, not market performance or complete parity.
  [Native fill model](https://nautilustrader.io/docs/latest/concepts/backtesting/fill-models/).
- **LEAN**: eight C# cases were compiled against the exact pinned stop
  method bodies with explicit stubs, not a full LEAN backtest. On synthetic
  gap, Immediate used 91.50 while Equity used 89.50 with 0.50 slippage;
  both default models filled the entire quantity. See [audit](LEAN_EXECUTION_AUDIT.md)
  and scoped generator. No replacement of Freqtrade/native TradeLab logic.
- **Live Binance**: a 94.69 s bounded run had two sessions. First WS handshake
  timed out at 23.02 s; retry synchronized (14.43 s handshake + 21.00 s REST
  snapshot), then held 35 s with 353 accepted diffs, no quote violations
  or sequence regressions, event-to-client p95 204 ms, and quote revoked
  on disconnect. An earlier separate forced reconnect passed; not a
  sustained reliability claim. The stability CLI remains public read-only.
- **Historical data**: audited 60 official BTCUSDT Spot hourly archive/sidecar
  pairs from 2021–2025. 53 met exact complete-hour continuity and seven did
  not. The longest clean continuous interval in that examined scope was
  April 2023–December 2025 (33 months, 24,144 bars). On 19,315 development
  bars, 896 settings across five families, zero survivors. The 4,829
  remaining public bars were not used for evaluation, no final holdout or
  threshold change. About 9.22 s legacy and 3.94 s additional families.
  This is not a five-year continuous series or a claim about every market.
- **Knowledge / forecast**: 44 research entries, 13 syntax-checked examples
  and three publisher citation verifications in the [read-only index](KNOWLEDGE_INDEX.md).
  No external code or prompts executed. [Forecast guard](FORECAST_ABLATION.md)
  enforces identical committed OOS horizons and time-safe checkpoint evidence.
  This is a forecast-vs-persistence diagnostic, not proof of better trading.
  Kronos remained blocked for this benchmark because an exact training-data
  cutoff bound to the pinned weights/tokenizer was not established. No
  Gemini API calls were made or risk decisions delegated.
- **Pine captures**: both observer-only files, input and warm-up guide,
  exact pin and static integrity receipt, plus a strict CSV parser. Core
  event parser rejects missing, duplicated or ambiguous rows; lifecycle
  fields are retained in the raw CSV and not certified by the core
  comparison. At this checkpoint no successful TradingView compilation,
  provider CSV, or platform parity is claimed.

The remaining framework-specific work and six reference-strategy definitions
are not represented as implemented. No fresh cTrader account session or
broker feed was accessed.
