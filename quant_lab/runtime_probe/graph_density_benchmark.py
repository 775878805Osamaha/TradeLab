"""Synthetic Full vs adjacency/packed adjacency benchmark; never an app parity gate.

Run from the repository root:
  PYTHONPATH=quant_lab python quant_lab/runtime_probe/graph_density_benchmark.py
"""
import argparse
import gc
import json
from random import Random
import statistics
import time
import tracemalloc

from pine_collections import PineArray
from pine_compact_fields import CompactFields
from pine_graph import DEFAULT_PERSISTENT_CELLS, MAX_PERSISTENT_CELLS, PineObject, object_ids
from pine_graph_index import indexed_object_graph
from pine_object_journal import ObjectMutationJournal

_MODES = ("full", "indexed", "packed")


def _record(width, value, link=None):
    fields = {f"value{i}": value for i in range(width)}
    if link is not None:
        fields["link"] = link
    return PineObject("Record", CompactFields(fields))


def _roots(size, branch_fraction):
    rng = Random(458317)
    widths = (2, 3, 2, 3, 2, 3, 8)
    records = [_record(widths[i % len(widths)], i) for i in range(size)]
    for i in rng.sample(range(1, size), int((size-1)*branch_fraction)):
        # Edges are backward-only but deliberately aliased through the root array.
        records[i] = _record(widths[i % len(widths)], i, records[rng.randrange(i)])
    roots = [PineArray("Record", records, lambda node: node.kind)]
    return roots, records


def _profile_allocations(roots, mode, budget):
    gc.collect()
    tracemalloc.start()
    try:
        if mode == "full":
            stats = {}
            result = object_ids(roots, cell_budget=budget, stats=stats)
        else:
            result = indexed_object_graph(roots, cell_budget=budget, pack_leaves=mode=="packed")
        retained, peak = tracemalloc.get_traced_memory()
    finally:
        tracemalloc.stop()
    # Keep the initial construction alive until after the sample.
    return dict(retained_bytes=retained, peak_bytes=peak, reference_count=len(result if mode=="full" else result[1]))


def _timing(values):
    wall, cpu = map(sorted, zip(*values))
    pick = lambda a, percentile: a[int(percentile*(len(a)-1))]
    return dict(wall_median_ms=statistics.median(wall), wall_p95_rank_ms=pick(wall,.95),
                wall_p99_rank_ms=pick(wall,.99), cpu_median_ms=statistics.median(cpu))


def _case(roots, initial_records, density, repetitions, budget):
    records = initial_records[:]
    roots[0]._items[:] = records
    expected_stats = {}
    validated = object_ids(roots, cell_budget=budget, stats=expected_stats)
    indexes = {mode:indexed_object_graph(roots, cell_budget=budget, pack_leaves=mode=="packed")[0]
               for mode in _MODES[1:]}
    rng = Random(3239)
    counts = {mode:dict(reused=0, reshaped=0) for mode in _MODES[1:]}
    ticks = {mode:[] for mode in _MODES}
    dirty_per_update = []
    for i in range(repetitions):
        journal = ObjectMutationJournal(validated)
        root = roots[0]
        # Force one structural edge write, even at 0 selected records.
        # Store mutation/journal cost is outside the timed validator.
        at = rng.randrange(len(records))
        journal.record_collection(root, "set")
        records[at] = root._items[at] = _record(2+(i&1), i)
        for index in rng.sample(range(len(records)), int(density*len(records))):
            record = records[index]
            journal.record_fields(record)
            record.fields["value0"] = -i
        dirty = journal.touched_storages()
        dirty_per_update.append(len(dirty))
        desired = {}
        answers = {}
        order = _MODES[i%3:]+_MODES[:i%3]
        if i%2:
            order = order[::-1]
        for mode in order:
            cpu, wall = time.process_time_ns(), time.perf_counter_ns()
            if mode=="full":
                answers[mode] = object_ids(roots, cell_budget=budget, stats=desired)
            else:
                packet_index, answers[mode], observed = indexed_object_graph(
                    roots, cell_budget=budget, previous=indexes[mode], dirty=dirty,
                    pack_leaves=mode=="packed")
                indexes[mode] = packet_index
            ticks[mode].append(((time.perf_counter_ns()-wall)/1e6, (time.process_time_ns()-cpu)/1e6))
            if mode != "full":
                counts[mode]["reused"] += observed["indexed_graph_reused_nodes"]
                counts[mode]["reshaped"] += observed["indexed_graph_reshaped_nodes"]
                # Check after timing; the full scanner is guaranteed to run once.
                counts[mode]["final_stats"] = {key:observed[key] for key in ("cells","references")}
        validated = answers["full"]
        for mode in _MODES[1:]:
            if answers[mode] != validated or counts[mode]["final_stats"] != desired:
                raise RuntimeError("cached graph differs from the full reference")
    return dict(seeds=len(initial_records), dirty_requested=density,
                dirty_stores_median=statistics.median(dirty_per_update),
                accepted_budget=budget, final_stats=desired,
                timings={mode:_timing(ticks[mode]) for mode in _MODES},
                index_packets=counts)


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--sizes", type=int, nargs="+", default=[128,2048,12000,35000])
    parser.add_argument("--densities", type=float, nargs="+", default=[0,.001,.01,.1,.5])
    parser.add_argument("--branch-fractions", type=float, nargs="+", default=[0,.125])
    parser.add_argument("--repetitions", type=int, default=12)
    args=parser.parse_args()
    if (not all(2<=n<=40000 for n in args.sizes) or not 3<=args.repetitions<=80
            or not all(0<=d<=1 for d in args.densities+args.branch_fractions)):
        parser.error("bounded sizes [2,40000], fractions [0,1], repetitions [3,80] required")
    print(json.dumps(dict(scope="synthetic shape/density sweep; excludes journal/evaluation; "
                          "memory is tracemalloc around fresh validation; isolated diagnostic limit only",
                          repetitions=args.repetitions, order="rotating with alternate reversals")),flush=True)
    for branch in args.branch_fractions:
        for size in args.sizes:
            roots, records = _roots(size, branch)
            budget = DEFAULT_PERSISTENT_CELLS if size*6<DEFAULT_PERSISTENT_CELLS else MAX_PERSISTENT_CELLS
            counts={mode:_profile_allocations(roots,mode,budget) for mode in _MODES}
            for density in args.densities:
                row=_case(roots,records,density,args.repetitions,budget)
                row["branch_fraction"]=branch
                row["initial_index_allocation"]=counts
                print(json.dumps(row),flush=True)


if __name__=="__main__":
    main()
