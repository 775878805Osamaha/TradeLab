# Stage 11: isolated vn.py CTA backtest

The Stage 11 probe is not a new provider, strategy runtime, or installed production
dependency. The code invokes unmodified upstream `BacktestingEngine.run_backtesting()`
and `calculate_result()` on in-memory bars only. No gateway, exchange API, database,
research holdout, private reference file, or external order was used.

## Pins and boundary

- [vn.py 4.5.0 package metadata](https://pypi.org/project/vnpy/4.5.0/), MIT.
  Wheel `vnpy-4.5.0-py3-none-any.whl`: SHA-256
  `69d95de6a78812c5617fea1475ac5ce29fdee279c6c44dc4689738aff9bd0fcd`.
- [vn.py CTA Strategy 1.4.1 package metadata](https://pypi.org/project/vnpy-ctastrategy/1.4.1/), MIT.
  Wheel `vnpy_ctastrategy-1.4.1-py3-none-any.whl`: SHA-256
  `d625ebbff1fcf1a61794bf7c75c13f4bcfea333b3d80d0ada36292a09100288f`.
- Verified both wheels byte-for-byte against the upstream PyPI JSON release
  metadata. Ran in a scratch venv with Python 3.12.16, NumPy 2.5.5, Pandas 3.1.2,
  TA-Lib 0.6.8, Plotly 6.8.0, DEAP 1.4.4, moocore 0.1.10, loguru 0.7.3,
  tqdm 4.67.3, tzlocal 5.3.1, and requests 2.32.5. The vn.py GUI extras
  were not installed.
- Linux `no_new_privs` and seccomp installed before importing either engine package;
  native filter denies socket, socketpair, network I/O, io_uring and subprocess
  exec syscalls. IPv4 and Unix-socket creation returned EPERM, tested in-process.
  One fresh per-probe working directory and HOME were used for upstream settings,
  and three separate process repeats used an empty, explicitly set environment.
  This is a **network execution guard**, not a general-purpose sandbox for an
  arbitrary untrusted strategy.

## Observations

| Fixture | Actual vn.py result | Pine comparison scope |
|---|---|---|
| Two directions × adverse gap × volume 0.25 or 100 × slippage 0 or 0.50 (8 cells) | 2.5 units at 100 then full 2.5 at 90 long / 110 short, independent of bar volume. Limit orders are crossed first, then existing stop orders; matching precedes the strategy's bar callback. | At 0.00 slippage the 4 cells match prices, bar numbers, fees and net. At 0.50 the 4 cells match timing, fees and net in these symmetric round trips but not fill prices. |
| Buy limit exactly at low 98; sell limit exactly at high 102 (2 cells) | Inclusive touch, fills fully on bar 2 at requested price. | Outside this Pine next-open adapter's executable limit-entry subset; no equivalence asserted. |
| Long and short on a contiguous checksum-verified public 48-hour January 2025 Binance BTCUSDT development slice (2 cells) | Buy/sell lead to simulated quantity 2.5 at bar 2 open (93607.74) and end on bar 46 open (97212.69). The short is a simulation; it is not proof Spot supports naked shorts. | Fill bars, direction, quantity, prices, and commissions match; absolute net delta at most 8e-12. |

Each of the 12 scenarios used an independently constructed ledger for fills and
P&L. The aggressive limit price in the open-fill scenario creates a next-bar-open
comparison only; it is **not** a vn.py market-order test. The actual fills in
vn.py retained observed opening prices with nonzero configured slippage: vn.py
booked 0.50 per unit per fill separately under daily slippage cost, whereas Pine
changed fill prices by 0.50 in the adverse direction and calculated fees on the
modeled fills. Net and commission coincide in these symmetric samples; that
identity is not a general model guarantee.

Volume 0.25 is an intentionally severe diagnostic. No partial fills, order book,
queue position, tick mode, latency, broker margin, or usable live order lifecycle
were proven. Do not replace the Pine broker or add vn.py to core dependencies:
these fixtures demonstrate useful **independent OHLC triangulation**, but no
new liquidity or matching fidelity. The 48 public bars are a mechanics fixture,
not evidence of trading performance.

The normalized execution ledger, excluding timing, hashed identically across
all four runs: `44135516dacf9bd18bb60c27a2f7f19d7e9bc159826cc230266e8304b4a30fac`.
Three clean-environment CLI repeats (including dependency imports) took
0.598–0.656 s, median 0.612 s (host diagnostic only; no cross-engine benchmark).
Default suite: 2 pass, one optional integration skip. Opt-in isolated suite with
public fixture: 3/3 pass, validating the 12 native fixture ledgers.

## Reproduce

Provision the listed optional wheels in a disposable Linux environment with
`libseccomp.so.2`; no credentials are needed. For public data use the
[Binance public monthly archive](https://data.binance.vision/data/spot/monthly/klines/BTCUSDT/1h/BTCUSDT-1h-2025-01.zip)
and its official `.CHECKSUM`. SHA-256 consumed by the validator:
`e7f2aaa5396a8062a57ab29ce9fab2d76b2c84ec58815d4ab7b3fe16f78c7118`.
The CLI verifies name, archive hash and first 48 bars' time contiguity. With no
archive arguments, it runs the 10 synthetic cases.

```bash
TRADELAB_VNPY_OFFLINE=1 \
TRADELAB_VNPY_BTC_ARCHIVE=/absolute/BTCUSDT-1h-2025-01.zip \
TRADELAB_VNPY_BTC_CHECKSUM=/absolute/BTCUSDT-1h-2025-01.zip.CHECKSUM \
python -m unittest discover -s quant_lab -p test_offline_vnpy_stage11.py -v

python quant_lab/offline_vnpy_stage11.py \
  --archive /absolute/BTCUSDT-1h-2025-01.zip \
  --checksum /absolute/BTCUSDT-1h-2025-01.zip.CHECKSUM
```
