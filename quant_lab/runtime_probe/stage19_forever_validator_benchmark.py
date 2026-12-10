"""Run the exact archived Forever acceptance with one host-only graph profile.

Example: PYTHONPATH=quant_lab python -m runtime_probe.stage19_forever_validator_benchmark
  --mode full --baseline PRIVATE_REFERENCE.zip --supplement PRIVATE_FEED.zip

Adaptive is a deliberately experimental comparison: no cap change, no persisted
index from a full-validation phase, and no selection by script or symbol name.
Wall, CPU and RSS are per fresh invocation. Pin a common core and alternate
modes externally. Optional per-operation collection is a separate profile.
"""
import argparse
import json
from collections import Counter
from pathlib import Path
import resource
from statistics import median
from time import perf_counter, process_time
from unittest.mock import patch

import ict_forever_acceptance_stage12 as gate
from pine_runtime import PineRuntime


def run(baseline, supplement, mode, *, audit=False):
    if mode not in {"full", "ordinary", "packed", "adaptive"}:
        raise ValueError("unknown experimental graph profile")
    timings = []
    decisions = Counter()
    peak = {"cells": 0, "references": 0}
    # Only completed observations influence the next bar. Packing is otherwise
    # identical to the existing journal/index options; Full is the fallback.
    previous_ratio = 1.0

    class Measured(PineRuntime):
        def __init__(self, *args, **kwargs):
            kwargs.update(object_mutation_journal=True, compact_object_storage=True,
                          incremental_graph_validation=mode in {"ordinary", "packed"},
                          compact_graph_leaf_packets=mode == "packed")
            super().__init__(*args, **kwargs)
            self.measure_operations = audit or mode == "adaptive"

        def step(self, *args, **kwargs):
            nonlocal previous_ratio
            prior = self._committed_graph_stats or {}
            if mode == "adaptive":
                # Predeclared stress rule based on enough nodes and a low
                # prior dirty fraction. It is a hypothesis, not a default.
                enable = (prior.get("references", 0) >= 4096 and previous_ratio < .01)
                if not enable:
                    self._committed_graph_index = None
                self._incremental_graph_validation = enable
                self._compact_graph_leaf_packets = enable
            decision = "packed" if self._compact_graph_leaf_packets else (
                "ordinary" if self._incremental_graph_validation else "full")
            decisions[decision] += 1
            begin = perf_counter()
            result = super().step(*args, **kwargs)
            timings.append((perf_counter() - begin) * 1e3)
            if self.measure_operations:
                o = self.last_operation_counts
                refs = o["persistent_graph_references"]
                peak["cells"] = max(peak["cells"], o["persistent_graph_cells"])
                peak["references"] = max(peak["references"], refs)
                previous_ratio = o.get("journal_written_containers", 0) / max(1, refs)
            return result

    cpu, wall = process_time(), perf_counter()
    with patch.object(gate, "PineRuntime", Measured):
        receipt = gate.run(baseline, supplement)
    samples = sorted(timings)
    return dict(mode=mode, instrumented=audit or mode == "adaptive",
                decisions=dict(decisions), peak_graph=peak if audit or mode == "adaptive" else None,
                cpu_s=process_time() - cpu, wall_s=perf_counter() - wall,
                rss_kib=resource.getrusage(resource.RUSAGE_SELF).ru_maxrss,
                bar_ms=dict(median=median(samples), p95=samples[int(.95*(len(samples)-1))],
                            p99=samples[int(.99*(len(samples)-1))], maximum=samples[-1]),
                acceptance=receipt)


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--baseline", required=True, type=Path)
    p.add_argument("--supplement", required=True, type=Path)
    p.add_argument("--mode", required=True, choices=("full", "ordinary", "packed", "adaptive"))
    p.add_argument("--audit", action="store_true")
    a = p.parse_args()
    print(json.dumps(run(a.baseline, a.supplement, a.mode, audit=a.audit), sort_keys=True))
