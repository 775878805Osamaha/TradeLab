# Stage 13: real archived-data desk workflow witness

The 13-role registry is a deterministic owner-run research workflow, **not 13
autonomous trading agents**. This diagnostic executed the existing desk twice
in fresh scratch roots with network denied by Linux seccomp. It neither changes
the role policy nor enables remote scheduling, the private holdout, portfolio
approval, or paper/live order routes.

Three official [Binance Spot 1h public archives](https://data.binance.vision/?prefix=data/spot/monthly/klines/)
(BTCUSDT, ETHUSDT, SOLUSDT; January 2025) were independently checked against the
provided published SHA-256 files. Each run consumed only the first 595 of 744
closed bars in each market's development fixture. Each remaining 149-bar
public tail stayed outside dataset parsing and evaluation.

## Executed and verified

- **10 roles executed deterministic tasks** on each cycle; both runs wrote
  17 audit events. The auditor verified each live audit chain against its
  local returned head. These heads are not third-party signatures.
- Warehouse: exact round trip on audited BTC OHLCV rows through DuckDB /
  Parquet. Market scout: independent locally calculated indicators compared
  to real TA-Lib outputs. Research: 896 variants across five families
  (800 legacy + 96 additional), no approved selection.
- QuantStats verified **seven** reference metrics from the identical
  simulated marked equity, with explicit 8,760 hourly periods/year and zero
  effective annual risk-free convention. Short history is not a one-year
  performance test. No feed request was made through package dependencies.
- Native skfolio/CLARABEL fitted on the development train split only and
  measured frozen weights on the later development-validation split. The
  fit and held-forward return digests were identical on both runs. This is
  an allocation diagnostic, without trading permission or performance
  guarantees.
- Independent validator, risk officer and execution trader each emitted a
  limited **observation** and remained explicitly **blocked** from final-data
  validation, paper-risk approval, and broker submission respectively.
  No live or paper order was submitted.

Digest for both normalized audit event sequences:
`449f26f37a7f4dbc90a505e30a47aab7a63c5160de5c45c888d6a1b987a0d4d7`.
Time-bearing audit heads intentionally differ. Normalization excludes
timing and wall-clock audit labels, not route states, digests, or results.
The ordinary result SHA-256, QuantStats equity hash and portfolio train and
evaluation hashes match across runs. First and second executions in one
process took 4.799 s and 0.828 s respectively (warm libraries, not an
application-wide performance claim). The isolated scratch profile used Python
3.12.16, DuckDB 2.0.1, TA-Lib 0.6.8, QuantStats 0.0.86, skfolio 1.15.10,
CLARABEL 0.11.1, NumPy 2.5.5 and pandas 2.3.3. No new dependency was added to
the default profile. Linux process-kill evidence for the queue is separate:
[worker recovery report](RESEARCH_PROCESS_RECOVERY_STAGE13.md).

```sh
# With the optional desk profile in a separate Linux environment.
python quant_lab/desk_witness_stage13.py /path/to/archive-directory \
  --acquired-utc '2026-12-10T09:13:06+00:00'
TRADELAB_STAGE13_DESK_ARCHIVES=/path/to/archive-directory \
python -m unittest discover -s quant_lab -p test_desk_witness_stage13.py -v
```

## Full LEAN runtime still blocked

Stage 13 checked the official OCI alternative rather than rerunning the
existing Stage 11 source-method probe. The pinned
[official Dockerfile](https://github.com/QuantConnect/Lean/blob/58c3d0e53eae4e39b51afab36c58bba6a5fdd680/Dockerfile)
uses `dotnet QuantConnect.Lean.Launcher.dll`. The environment had no
Docker/Podman/OCI runtime or daemon socket. Its unprivileged network
namespace request failed to create a NETLINK_ROUTE socket (EPERM). Official
Docker Hub catalogue, the anonymous registry authentication endpoint, and
OCI registry ping timed out before a manifest or verified layer arrived.
Official NuGet index and GitHub release query timed out as well. Stage 11's
verified .NET SDK download did not produce a LEAN Launcher binary.
No alternate unapproved image mirror, network bypass, license action, or
broker was used. No full LEAN launch, backtest or parity is credited. Next
evidence requires a sanctioned isolated runner with official image/manifest
and disabled external execution, or approved access to official NuGet
dependencies and the pinned source build.
