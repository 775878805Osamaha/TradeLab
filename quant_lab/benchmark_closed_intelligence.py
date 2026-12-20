"""Deterministic Linux fixture. Run under the existing indicator profile."""
import json
import math
import resource
from time import perf_counter
import numpy as np

from closed_intelligence import advance
from indicator_reference import run_reference
from test_indicator_reference import candles
from market_data import Dataset
from hashlib import sha256


def benchmark(count=10000):
    prices = [100 + 4*math.sin(i/53) + .001*i for i in range(count)]
    start = perf_counter()
    state = None
    prefix = []
    for i, price in enumerate(prices):
        state = advance(state, price)
        if i < 64:
            prefix.append(state.level)
    elapsed = perf_counter() - start
    # Independent Gaussian conditioning: each endpoint uses only its own prefix.
    errors = []
    for n in range(1, len(prefix)+1):
        diff = np.diff(np.eye(n), axis=0)
        system = np.eye(n) + 100 * diff.T @ diff
        endpoint = np.linalg.solve(system, np.array(prices[:n]))[-1]
        errors.append(abs(float(endpoint)-prefix[n-1]))
    digest = sha256(json.dumps(prices, separators=(",", ":")).encode()).hexdigest()
    report = run_reference(Dataset(candles(prices), {"sha256": digest}))
    if max(errors) > 1e-9 or any(r["status"] != "match" for r in report["indicators"].values()):
        raise AssertionError("independent comparison failed")
    return dict(scope="synthetic hourly candles, Linux CPU only, price vector digest",
                indicator_report=report, kalman_ms=1000 * elapsed, endpoints=len(errors),
                maximum_absolute_error=max(errors),
                whole_process_peak_rss_kib=resource.getrusage(resource.RUSAGE_SELF).ru_maxrss)


if __name__ == "__main__":
    print(json.dumps(benchmark(), indent=2, allow_nan=False))
