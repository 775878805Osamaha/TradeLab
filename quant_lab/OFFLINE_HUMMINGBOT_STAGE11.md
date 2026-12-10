# Stage 11: compiled Hummingbot L2 order-book check

[Hummingbot wheel 20261118](https://pypi.org/project/hummingbot/20261118/),
Apache-2.0 per wheel license. Linux CPython 3.12 manylinux_2_39 x86-64 SHA-256
verified against PyPI:
`ddc557e48a45bbf1d26dc1b78aaa318ecca553eced1e48e947b45f52a939949c`.
Ran the wheel's native Cython OrderBook component without changing upstream
code, on glibc 2.41, with the same Linux seccomp no-network guard used for
[vn.py](OFFLINE_VNPY_STAGE11.md). No external account, connector, strategy,
private data, or live order was used.

- One-unit buy across the two posted asks: 0.25 at 100 and 0.75 at 100.01.
  VWAP 100.0075, marginal price 100.01. One-unit sell traverses both bid levels
  in the opposite direction.
- Requesting three units reaches the two units of displayed liquidity only.
  Repeating an identical simulation returns exactly the same result; these are
  **queries**, not consumption of the book by actual filled orders.
- An explicit synthetic diff removes the best ask and reduces the second to
  0.5. The new query fills 0.5 at 100.01 and 0.5 at 100.20. Independent
  native snapshot-plus-diff restoration returns the same rows and diff ID 11.

All 11 fields of the native result matched independent expectations. Three
subprocess runs produced the same SHA-256 normalized ledger
`4e73dda32541da5e27077ab4bed07325a2764f471ce6b42a6fca66c839405f92`,
median 0.432 s (0.338–0.442 s including imports). Native opt-in tests 2/2;
public default one local fixture test, one skip.

This demonstrates independent L2 book query behavior, not venue queue
priority, simulated consumption or a real Binance connector's sequencing on
lost/reordered frames. Do not use it to modify historical Pine fills: Hummingbot
uses explicit posted depth, unlike a model inferring liquidity from an OHLC
bar. No full Hummingbot runtime, strategy or production dependency is approved.

```sh
# Run in an isolated Linux environment with the pinned optional wheel.
TRADELAB_HUMMINGBOT_OFFLINE=1 \
python -m unittest discover -s quant_lab -p test_offline_hummingbot_stage11.py -v
python quant_lab/offline_hummingbot_stage11.py
```
