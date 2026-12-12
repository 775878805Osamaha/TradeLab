# Native Pine Replay reference audit

Source: TradingView Pine Logs panel downloads from Binance Spot BTCUSDT, 5 min,
UTC. Main window: 2025-12-01 00:00 inclusive to 2025-12-03 00:00 exclusive.
No subscription was purchased. The captures are historical Replay snapshots,
not live tick-by-tick captures. An ordinary chart outside Replay did not
produce logs for this historical window with the available access.

| Case | Closed bars | Result |
|---|---:|---|
| Forever default, alternate Replay prefixes | 576 each | 17 FVG each; liquidity sweeps 154 vs 140; 14 candle event multisets differ |
| Forever expanded, first loaded Nov 17 | 576 | 1,152 core/aux records, 17 FVG, 140 sweeps, no target/invalidation/ERL lifecycle events observed |
| Fractal default, alternate Replay prefixes | 576 each | Same core and supplemental events; 526 no-event bars per run |
| Fractal wick projection variant, first loaded Nov 17 | 576 | Three target levels on each of 14 bars; at most five recorded events on a bar; zero observer errors |
| BTCUSDT 5m / BTCUSDT and ETHUSDT 1h | 4,608 / 384 each | Complete grids Nov 17 to Dec 3 UTC, exclusive end |

Forever: first substantive difference was a bearish liquidity sweep on the
Dec 2 17:15 candle (close 17:20 UTC), present in the first run only. Pure order
changes are not missing events. Replays were run with differing prefixes/cut
points. The result is not a causal diagnosis of Pine lookahead or repainting.
No SMT or Order Block event was observed in this sample; absence does not
provide coverage. The core Forever observer coalesces identical tuples.
Fractal target presence is an intentional input variant, not an instability.
No event class is marked verified merely because its output channel exists.

Scope: neutral bias, one history unit, 5m→1h. Forever automatic OB
invalidation and projections 2,3; automatic SMT off; manual peer
BINANCE:ETHUSDT Spot, inversion and second peer off. Fractal early CISD
enabled; baseline projections off, separate wick -1,-2,-3 variant.
Fractal logging source executed in TradingView:
`fractal_capture_pine_logs.pine`.

The checked-in verifier rejects malformed, missing, duplicated and wrong
scope log envelopes and compares event multiplicities and candle grids. It
does not certify TradingView-vs-TradeLab or live no-repaint behavior.
No tracked general Pine v6 source runtime was found in TradeLab. Its
fixed-study calculators cannot accept these scripts. No first TradeLab
engine divergence can be measured until there is an actual runtime.

Raw and normalized market payloads are not published in this repository
([TradingView terms](https://www.tradingview.com/policies/)). Source
attribution, aggregate QA and raw-byte integrity hashes are retained:

```text
e94075c9f8f9ab0f243a30e5002b920ab29b9dd9d345b27b3a74e0dde44d2212  Forever_Model_Pine_Logs.csv
fc326b9ca95f41b82f2019d4d3ca01c227183565bfbf4c0c167e557c6f99f5a9  Forever_Model_Pine_Logs_Repeat.csv
21559ad268b0d3eb96312bf69a5856feed664fafded9ed06f18a7bf88487ef8b  Forever_Model_Pine_Logs_Expanded.csv
f20f7429ff6bdceeecb5d6c2329b2bdaf88f519ec33d088418e6e0b7b337b98b  Fractal_Model_Pine_Logs.csv
724f1e43282d9f943edbdf1e0718bb418667b1d96f412b4adbd9a94620738dde  Fractal_Model_Pine_Logs_Repeat.csv
8525e896eff382c9a66924ced4a48aa2cdcd4ca1f75e27c11fec76f17950a751  Fractal_Model_Pine_Logs_Projections.csv
cec6a61abb92e1d86549d434e611b50a7be66fc46edde011845b57b37326890d  TradingView_BTC_ETH_1h_Pine_Logs.csv
f2ef46be23d7afe7062ade173c8baab04643984903de8f5595e570810fce483d  TradingView_BTCUSDT_5m_Pine_Logs.csv
```
