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

## Phase 2: verified offline workflow and paper primitives

The phase-1 CLI remains available for backwards compatibility. Use phase 2 for
audited inputs. These are **local, isolated, paper/research-only tools**. No
account login, order route, server deployment, Android build, or automation is
performed by any command here.

```sh
PYTHONDONTWRITEBYTECODE=1 python -m unittest discover -s quant_lab -v
python quant_lab/market_data.py INPUT.csv MANIFEST.json --receipt new-receipt.json
python quant_lab/pipeline.py research DEVELOPMENT.csv MANIFEST.json --study-bars 744 --output proposal.json
python quant_lab/pipeline.py judge SEALED_FINAL.csv JUDGE_MANIFEST.json --proposal proposal.json --ledger /owner-private/judge.sqlite --output verdict.json
python quant_lab/breakout_run.py ASSET.csv ASSET.json BTC.csv BTC.json --output ablation.json
python quant_lab/engine_compare.py FIRST_TRACE.json SECOND_TRACE.json
```

- Import requires a timezone-bearing manifest with SHA-256, provider, symbol,
  timeframe, format and extraction timestamp. Binance supports Spot native 12-column
  klines with explicit timestamp unit. cTrader accepts normalized OHLCV with
  declared broker/account scope, price basis, tick/contract details and UTC
  trading-session intervals. No filling missing bars or inferring spread.
  A checksum proves byte integrity, not that a caller's provenance claim is true.
- Keep the entire final dataset and the **same durable judge ledger** inaccessible
  to researchers and optimizers. The research entry point takes only the
  development partition. For a predeclared total N, rows [0,floor(0.6N)) train,
  [floor(0.6N),floor(0.8N)) validate, remainder final. The owner/Judge invocation
  reserves the candidate and time interval before evaluation; overlapping final
  periods or a second attempt are rejected even if repacked or the process
  failed. This is application isolation on an owner-controlled host, not a
  remote authentication or leakage-proof service. Transfer the proposal via a
  trusted channel, attest its origin, keep backups, and isolate OS credentials.
  Neither acceptance nor the descriptive bootstrap intervals grant trading
  approval or account permissions. Multiple-testing correction, rolling
  walk-forward, survivorship control and cross-engine matching remain open.
- Each research pass tests 800 configurations of **one** moving-average family.
  Next-open simulation applies assumed fees and slippage, 1x/1.5x/2x
  stress and the worst eligible asset week as a limited historical proxy.
  Sample gate: >=30 trades for each cost case, not a statistical guarantee.
  The reports distinguish gross winning and losing trade P&L (each trade net
  of its modeled costs) from net strategy P&L, and label Sharpe/Sortino per bar.
- The breakout is **signals only**: frozen preceding 30-minute high/low,
  strict three closes or a 5x bar; 2.5x mean of the preceding 15 bars;
  BTC adverse close-to-close move over 15 minutes no more than 0.3%;
  invalidation at the broken level. The target is before an eligible
  prior opposing extreme within 240 bars, offset by 5 bp; no target
  means no signal. The report checks all eight combinations of the three
  confirmation/volume/BTC gates. Signal counts are not fills or profitability.
- The local paper ledger requires explicit owner approval for strategy ID,
  revision and symbol. It cannot accept a research report as approval. A strict
  latest quote must come from a trusted caller. It simulates one Binance Spot
  USDT long position with spread, slippage and fee-aware stop risk (1% default,
  2% cap, 4% daily halt). Emergency stop and loss latches persist; protective
  exits may still execute at the observed bid, including worse gap fills.
  No automatic re-arm, shorts, real routes, or connected market monitor.
- The engine comparison CLI stops at the first incompatible assumption,
  timestamp, calculation, signal or fill. The adapter schema is not a claim of
  adapters or parity with VectorBT, Freqtrade, Pine or TradingView.
- The durable local job queue leases authorized research work, detects stale
  workers, records audit events, and retries within declared bounds. The
  concrete worker executes audited development only, from an owner-only
  content-addressed spool. It never runs shell scripts or touches the paper
  ledger/final holdout. Jobs can survive process replacement; deployment and
  a worker watchdog/heartbeat for long jobs are not configured.

```sh
job=$(python quant_lab/local_worker.py --root /owner-private/local-lab enqueue research-001 DEVELOPMENT.csv MANIFEST.json --study-bars 744)
python quant_lab/local_worker.py --root /owner-private/local-lab work-once
python quant_lab/local_worker.py --root /owner-private/local-lab status "$job"
python quant_lab/local_worker.py --root /owner-private/local-lab result "$job"
```

### Verified public-data smoke

Use the official Binance ZIPs (including each published `.CHECKSUM`) below.
The reproducer checks independently pinned ZIP SHA-256, validates the exact
archive members/CSV rows, and passes only the development slice to research.

- [BTCUSDT spot 1h January 2025](https://data.binance.vision/data/spot/monthly/klines/BTCUSDT/1h/BTCUSDT-1h-2025-01.zip)
- [BTCUSDT spot 1m January 15, 2025](https://data.binance.vision/data/spot/daily/klines/BTCUSDT/1m/BTCUSDT-1m-2025-01-15.zip)
- [ETHUSDT spot 1m January 15, 2025](https://data.binance.vision/data/spot/daily/klines/ETHUSDT/1m/ETHUSDT-1m-2025-01-15.zip)

```sh
python quant_lab/reproduce_binance_smoke.py PATH_TO_LOCAL_ZIPS NEW_OUTPUT_DIR
```

Observed 744 closed hourly bars, 595 development inputs (446 train, 149
validation), 800 variants, 661 passing the in-sample gate, 12 evaluated on
validation after shortlisting, zero passing. No final candidate or validated
profit. The public dates are reproducibility samples, not a confidential
holdout. Separate aligned 1-minute audit used 1,440 real bars per symbol:
9 potential signals with the three gates off (stops/targets and other invariants
still applied), 2 with all gates on. No fills or performance attribution.
The owner-only worker CLI also reproduced the 800-variant and zero-finalist
development result from the immutable spool. cTrader has no live credential or
broker-history verification in this phase.

### Engineering reference audit (read-only; no copied code)

| Reference | Inspected behavior | Decision |
|---|---|---|
| [Grok Bot Trader, 09f091c](https://github.com/roan-maverick/Grok-Bot-Trader/tree/09f091cd28354f2b07b30cc297012f510c844bae) | Desk routing, deterministic risk gates, paper broker and tests; MIT | Prefer an independently implemented atomic ledger, not shared agent permissions. Promotional returns unverified. |
| [AI Trading Strategy Agents, 545c176](https://github.com/roan-maverick/ai-trading-strategy-agents/tree/545c1767c5605ab9bc8cdde696065fae2785a0cc) | AST allowlist and causal operators; backtest gates and synthetic demos; MIT | Protect the final period independently; data used to rank is validation, not final evidence. |
| [Freqtrade, 6aba297](https://github.com/freqtrade/freqtrade/tree/6aba2974846362a729021d053a48f0366fbfd50f) | Full versus sliced lookahead analysis and execution tests; GPL v3 | No vendoring. Consider a separate adapter after license review and matched fills. |
| [VectorBT, 16eae93](https://github.com/polakowo/vectorbt/tree/16eae937db92ce990db544af5ac9434b1b1f4226) | Vectorized portfolio/order ordering and tests; Apache + Commons Clause | No installation or hosted distribution before license review. Compare event rows before aggregate returns. |

### Not delivered yet

Flutter screens, deployed 24/7 worker and
scheduling, live data feed for paper, the ten independently permissioned
agents, fully automated optimization, closed-trade breakout ablation, full
portfolio allocation, cTrader historical arrival and fills, Pine/Replay
adapters and TradingView parity. Nothing here deploys an active strategy.


### Owner-only read API (local)

After a local worker has completed an audited job, its real job dashboard,
list, audit trail and JSON report are available over FastAPI. The lookup checks
the content hash each time; no write, credentials, job submission or paper
execution endpoint is exposed. Run on the trusted machine only:

```sh
python -m pip install -r quant_lab/requirements-api.txt
export QUANT_LAB_READ_ROOT=/owner-private/local-lab
# Inject QUANT_LAB_READ_TOKEN as an owner-controlled environment secret.
python -m uvicorn --app-dir quant_lab read_api:create_app --factory --host 127.0.0.1 --port 8787 --no-access-log
```

The owner supplies the token in the HTTP Authorization Bearer header.
Do not pass it in URLs or place it in files committed to Git. Endpoints are
`GET /v1/dashboard`, `GET /v1/research/jobs`,
`GET /v1/research/jobs/{job_id}` and
`GET /v1/research/jobs/{job_id}/report`. A private deployed API still needs
TLS, credential rotation and principal-level authorization, rate limits,
backup/monitoring, and device connection testing.

For the verified DuckDB/Parquet, APScheduler, and TA-Lib integration, runbook,
role matrix boundaries and measured timings, see [Infrastructure](INFRASTRUCTURE.md).
The broader upstream review is in [Dependencies](DEPENDENCIES.md).

See [Engine integration](ENGINE_INTEGRATION.md) for observed CCXT/Cryptofeed
boundaries, independent VectorBT/Freqtrade tests, QuantStats and skfolio results,
cTrader requirements, ICT/SMC sources and reproducible long-run evidence.
