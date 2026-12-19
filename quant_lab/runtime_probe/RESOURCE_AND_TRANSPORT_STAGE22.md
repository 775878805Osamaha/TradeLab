# Stage 22 Linux resources and official public transport

Baseline: Stage 21 documentation tree `e7e58602b20d9d9f86b6cde4cba266d73f57db6f`. The Stage 22 patch does not change runtime ceilings or production transport defaults.

- Process supervisor uses Linux parent-death signaling on the executing child, checks the parent after installation to close the fork/exec race, and accounts for response validation before publication in the wall budget. It is not an OS security sandbox or a native Android result.
- Experimental owner-configured pressure combines Linux MemAvailable with the minimum currently declared cgroup-v2 hard/throttle headroom and explicit thermal zone thresholds when supplied. Unknown/malformed requested sources fail closed. The audit host did not expose configurable cgroup pressure or thermal sensors for the new options; those paths only have controlled-input coverage.
- `worker-live.json`: four small Linux CPython Pine runs (2,048 synthetic bars per request) using physical MemAvailable and measured actual worker CPU/RSS. Twice run serially and once together across Standard and Heavy. All exact digests matched, all reservations released. This only demonstrates process isolation and budget handling on these workloads and does not imply a performance change in Forever.
- Standard still rejects the existing Stage 21 long Forever receipt on live logical cells, RSS, CPU, and wall time; Heavy rejects cells, CPU, and wall time. Analysis classifies the existing receipt as within its current diagnostic envelope for the supplied Linux capacity, but is audit-only through this wire. Recommendation: keep all current caps; on the phone, wait for ARM64 process isolation and concurrent workloads on a measured authorized device before considering a separately reviewed analysis policy. Do not admit long Forever to the existing live chart worker.
- `official-routes.json`: authorized read-only official public Binance routes, current network path, no routing or timeout policy change. A CONNECT request with no observed proxy response is not evidence of provider outage. HTTP 101 is not quote synchronization. Transport durations are null when two ordered milestones are not available, and CONNECT/TLS are distinct from request-to-header time. Clock marks exclude raw hostnames/IPs/headers and response bodies.

Reproduce the tests without app builds:
```sh
PYTHONDONTWRITEBYTECODE=1 PYTHONPATH=quant_lab python -m unittest \
 runtime_probe.test_stage22_worker_lifecycle runtime_probe.test_stage21_host_pressure \
 runtime_probe.test_stage18_workload_recovery runtime_probe.test_supervised_worker_stage17
PYTHONDONTWRITEBYTECODE=1 PYTHONPATH=quant_lab python -m unittest \
 quant_lab/test_binance_network_diagnostics.py quant_lab/test_binance_attributed_research.py \
 quant_lab/test_binance_live_smoke.py quant_lab/test_binance_stability.py
```

Source for the two public, no-auth endpoints: [Binance Spot market-data-only URLs](https://github.com/binance/binance-spot-api-docs/blob/master/faqs/market_data_only.md).

`prechange-supervisor-crash.log` compares the exact Stage 21 trampoline file extracted from its recorded git tree to Stage 22, using the same Linux exec path and real Pine digest: PR_GET_PDEATHSIG read 0 before and SIGKILL (9) after. The focused process test separately observes a stopped Pine interpreter before killing its owner, then verifies replacement service produces a complete output.

The separate public combined-stream run (4 × 65 second planned holds, BTCUSDT and ETHUSDT, three 5-second disconnects) opened 4/4 WebSockets in 16.47–21.92 s but verified only 2/8 symbol holds: 1,303 accepted updates, zero verified adjacent reconnects, zero observed stale quote or sequence violations, both symbols hidden during every blackout. Of 16 REST Snapshot attempts, 10 expired after an observed CONNECT request without an observed reply, one after GET before target headers, one after headers without a verified complete body, and four succeeded at the HTTP/transport level. One shared window failed to observe fresh diffs despite successful REST on both symbols. These results show more than one transport boundary and do not certify a provider-side root cause or production readiness. The run began before the snapshot schema receipt enhancement; strict interval re-projection only uses the recorded milestones and does not assert a new schema observation.
