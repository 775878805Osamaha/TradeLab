"""Produce an aggregate-only post-checkpoint record of actual field reads."""
import argparse
import json
from pathlib import Path

import ict_historical_stage13 as historical
from pine_future_access_audit import observe_future_reads

# Reproduce the existing diagnostic run, not the default app budget.
_CHECKPOINTS = (7275, 10831)
_DIAGNOSTIC_CELL_BUDGET = 250_000


def run(market, native, *, track_arrays=False):
    original = historical.PineRuntime
    witnesses = []
    with observe_future_reads(track_arrays=track_arrays) as capture:
        class ObservedRuntime(original):
            def step(self, *args, **kwargs):
                if kwargs.get("mode") != "historical" or not kwargs.get("confirmed", True):
                    raise ValueError("future access audit requires confirmed historical commits")
                result = super().step(*args, **kwargs)
                if self.count in _CHECKPOINTS:
                    witnesses.append(capture(self.persistent, committed_bar=self.count,
                                             cell_budget=_DIAGNOSTIC_CELL_BUDGET))
                return result

        historical.PineRuntime = ObservedRuntime
        try:
            result = historical.run(market, native, "forever", graph_journal=True,
                                    compact_storage=True, graph_cell_budget=_DIAGNOSTIC_CELL_BUDGET)
        finally:
            historical.PineRuntime = original
    if not result["passed"] or result["exact"] != 180 or result["committed_bars"] != 10944:
        raise ValueError("pinned historical reference comparison failed")
    if len(witnesses) != len(_CHECKPOINTS):
        raise ValueError("future access cohort missing")
    result["future_observation"] = [row.snapshot(result["committed_bars"]) for row in witnesses]
    result["instrumented_run_is_not_a_performance_benchmark"] = True
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("market", type=Path)
    parser.add_argument("native", type=Path)
    parser.add_argument("--track-arrays", action="store_true",
                        help="track original array slots through script reads and mutations")
    args = parser.parse_args()
    print(json.dumps(run(args.market.read_bytes(), args.native.read_bytes(),
                         track_arrays=args.track_arrays),
                     indent=2, sort_keys=True))


if __name__ == "__main__":
    main()
