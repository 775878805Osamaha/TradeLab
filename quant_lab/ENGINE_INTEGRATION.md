# Verified research engines and market adapters

This batch extends the existing Quant Lab, not the production TradeLab chart.
A successful offline comparison is not broker authorization, a commercial
license determination, an approved strategy, or a deployment.

## What ran

| Library / engine | Implemented and observed | Explicitly not verified |
| --- | --- | --- |
| DuckDB / Parquet 2.0.1 | Previous archive, exact rows and hashes reused in the deterministic desk cycle. | Large cross-node load and operational database use. |
| TA-Lib 0.6.8 | Previous SMA, EMA, RSI, ATR comparison re-run in the cycle against independently implemented formulas, same pinned source. | Pine/TradingView/AHV10 equivalence, remaining indicators. |
| APScheduler 3.11.3 | Previous Asia/Aden dispatcher and UTC durable cursor retained. No operational scheduling added for paper or live markets. | Continuous deployment and event-driven risk monitoring. |
| VectorBT 1.2.2 | Optional private profile: 800 configurations on the same 446 BTCUSDT training candles in 0.693 s excluding imports. One predeclared comparison matched 108 modeled order events and 446 equity marks, within documented tolerances. | Daily risk halts in VectorBT screen, validation/holdout, other configurations' event parity; no hosted/commercial use adopted. |
| Freqtrade 2026.11 | Separate private, blocked-network backtest of an independently authored SMA strategy on the same 595 audited candles. Both engines recorded 70 trades. 139/140 observed timestamp+price events matched. | Forced final exit differs (TradeLab last close; Freqtrade last open); quantity and fee semantics differ. No full match, dry-run, or installation in the production package. |
| CCXT 4.5.96 | Public-only Binance Spot collector; eight tests, including actual CCXT transport against controlled HTTP fixtures, retries and preservation of native rows. | The official data host did not resolve from the collector host. No live CCXT snapshot or substitution. |
| Cryptofeed 3.0.5 | Separate private Python 3.13.18 test profile: actual OrderBook callback mapped into validated Spot depth state; ten tests. | REST and WebSocket timed out, so no usable live feed. No AGPL production dependency, vendoring or approved architecture. |
| skfolio 1.15.10 | Real research allocation on simulated BTC/ETH strategy sleeves from aligned official Binance minute bars, 960 fit / 480 chronological evaluation. 12.91 ms median over seven audits. Equal-weight beat fitted OOS net return (-0.590% vs -0.635%); fitted per-bar standard deviation was slightly lower. | No qualified strategies allocated or activated; this is not a production portfolio or independent families. |
| QuantStats 0.0.86 | Audited fixed simulation, seven matching independent metrics, actual Arabic HTML/CSV/JSON, 46.22 ms median over 31 warm runs. Desk role consumes the exact audited archive source. | Annualized-return/Calmar qualification on that short sample, PDF and scheduled delivery. |
| Lightweight Charts 5.4.0 | Reviewed source, license, and upstream touch tests. | Not installed in Flutter or used for Android parity; native chart retained. |
| cTrader gateway | Direct adapter for existing HTTPS read-only scope, exact account and broker symbol, fixed closed session pages, owner-verified tick/contract inputs and mandatory retained hashes. Supports XAUUSD/XAGUSD/NASDAQ/EURUSD/GBPUSD/USDJPY using exact provided broker names, no alias guess. Four tests. | No authorized account session available to this process; no verified quote, broker contract, or history for those symbols. A public gateway check timed out. No FXCM/Binance fallback. |

Native Python's pinned infrastructure, archive pipeline and independent role
gates remain separate from optional library environments. CCXT pins a
different idna version. VectorBT currently has a different pandas/NumPy
resolution from QuantStats. Do not merge their lock profiles or move
their optional private tests into deployment. Review notices, distribution and
network-use terms before shipping Freqtrade/VectorBT/Cryptofeed. See
[dependency audit](DEPENDENCIES.md); no upstream strategy code was copied.

## Expanded experiment

Verified the upstream SHA-256 sidecars of 18 official Binance Spot archives,
January–March 2025. BTCUSDT, ETHUSDT and SOLUSDT at 1h and 4h yielded **8,100**
source candles and **6,480** development candles. Across six datasets, the
engine evaluated **4,800 configurations** (800 of **one** strategy family per
dataset). No candidate passed validation. Public data is not confidential
holdout: the final partition was not evaluated. Thresholds did not change.
Observed 1h development run times 0.807–0.816 s and 4h times 0.207–0.211 s on
one development host, not a production capacity guarantee.

## Causal ICT/SMC experiments

[ICT_REFERENCE.md](ICT_REFERENCE.md) records pinned source and license evidence
for both CantoLab projects and which concepts are actually present, including
MTF lookahead and retroactive drawing risks. `ict_research.py` implements
independent FVG, SMT, order-block, liquidity sweep, CISD definitions with named
timing assumptions. It is not a Pine port. Tests check prefix invariance and
confirmation time. On 1,440 real aligned ETH/BTC M1 bars it identified 470 FVG,
148 SMT, 126 OB, 112 sweep and 350 CISD events. These are overlapping raw
signal counts, not trade counts, approvals or proof of returns. Each modeled
diagnostic sleeve uses only subsequent-open fills and stated costs; no real
execution. Median 21.20 ms over 21 warm runs.

## Desk routing and verification

`desk_runtime.py` makes the authorized owner development path executable:
pin source → Parquet archive/re-read → indicator comparison → research lease
and job → durable result and hash/role audit → isolated reporting diagnostic
→ response. The 13 role contracts are retained. **Nine** have deterministic
executed stages in the measured run, with QuantStats enabled; **four** are
explicitly inactive in that cycle: final Judge, portfolio allocation,
risk approval and execution. Separate local libraries/sandboxed broker are
available for research or eligible owner workflows, not wired to approve a
development result. No autonomous 13-agent service or self-modifying code.
Audit is hash-linked; owner-pinned head detects modification/truncation,
not privileged rewrite of both ledger and pin.

Workflow paths isolate main infrastructure from optional CCXT, QuantStats and
skfolio profiles. VectorBT, Freqtrade and Cryptofeed private runs are not
defaults in CI or distribution. Local result: 139 discovered test cases,
126 passed core, 13 optional cases skipped in core and exercised in the
appropriate private/runtime profiles. No APK, no main merge, no trading
orders, no policy changes or paid service.

### Next gates
- Owner-authorized cTrader read-only account and full broker contract/session
  evidence through the existing secure session path; live Binance endpoint and
  WebSocket reconnect/recovery in a supported environment.
- Match the final-fill convention, sizing, fees/slippage, Pine outputs and
  unchanged TradingView fixture event streams; block adoption on divergence.
- Deploy only after the owner chooses an authorized continuous host with
  restricted network, credentials, backups, watchdog and TLS. Wire Flutter
  screens to actual connected data; test chart parity on Android separately.
