# PERFORMANCE

Archived b89a5b33 Integration.md reports separate Linux GitHub IPC p99 1.893 ms, cold 248.762 ms. Do not combine with previous 19.27 ms series or claim handset performance. Recheck identical fixture before comparison.

2026-12-21 · P06-12 · fixed synthetic fixture only. Linux CPython 3.12.16 on the session host, 11,481 source rows, PRNG 34. TRADELAB_TEST_FULL_SYNTHETIC_IPC=1 python -m unittest -v replay_lab.test_full_context_ipc from quant_lab. Cold seek cursor 6000 342.99 ms. Indexed nearest-rank p50 1.957 ms, p95 3.345 ms, p99 5.382 ms, max 26.339 ms, 0 requests ≥1 second. Worker VmHWM 58,684 KiB sampled before repair. 638 anchors, 4,170 projections, 24 packs, 524,159 bytes. [Raw test output](evidence/replay-ipc-linux.txt).

GitHub [8f2feca5 Python job](https://github.com/775878805Osamaha/TradeLab/actions/runs/50687823833/job/156407863083) cold 332.635 ms, p99 2.138 ms, max 2.520 ms. Separate host from local. Variation from historical 1.893 ms warrants repeated same-runner samples before inferring regression. No Android measurements.
