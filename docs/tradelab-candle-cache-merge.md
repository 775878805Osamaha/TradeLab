# Bounded candle-cache merge

The two verified input windows are already ordered. Merge newest-first, keeping
at most the requested result length. Continue checking timestamp overlaps after
reaching that length so even a discarded historical prefix cannot hide a changed
closed candle. The older known volume still wins; an unknown value can be filled.

Linux Flutter 3.50.3 synthetic microbenchmark: two 100,000-row windows, 50,000
overlaps, 100,000 retained rows. All 16 runs returned the same 100,000 row
objects in the same order. Baseline used a 150,000-entry timestamp map and a
150,000-entry key list; candidate used neither. Inputs already existed and were
validated by each candidate; time does not include disk, network, startup, or
Android. Recorded wall microseconds (order ABAB BABA ABBA ABBA):

- Baseline: 102122, 65393, 44663, 62732, 46876, 54882, 72119, 73143.
- Candidate: 19245, 10858, 18379, 7172, 6787, 21200, 6659, 5936.
- Median 64.063 ms → 9.015 ms on this fixture; no device claim.
