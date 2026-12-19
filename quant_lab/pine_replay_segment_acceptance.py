"""Measure packed Replay using owner-authorized frozen AHV10 data and exact hashes.

Separate build and seek processes are intentional. Targets come from independent
recorded hashes obtained with continuous execution, not chosen from the index.
Never use an unapproved dataset or any reserved holdout.
"""
from argparse import ArgumentParser
from collections import Counter, defaultdict
from contextlib import ExitStack, nullcontext
from hashlib import sha256
from heapq import heappush, heapreplace
import json
import os
from pathlib import Path
from random import Random
from resource import RUSAGE_SELF, getrusage
import sys
from time import perf_counter, process_time, thread_time

from pine_replay_acceptance import load_ahv
from pine_replay_checkpoint import capture
from pine_replay_checkpoint_codec import CheckpointError
from pine_replay_checkpoint_segments import ReplayCheckpointSegmentStore
from pine_replay_durable_acceptance import _latency, state_sha, targets
from pine_replay_session import PineReplaySession

SPACINGS = (16, 18, 24, 32, 64, 128, 256, 512)
_TAIL_DETAIL = 16


def _layout(path, length, mode):
    # Fixed number of disk slots; no seek target influences segment boundaries.
    return ReplayCheckpointSegmentStore(path, segment_span=(length + 23) // 24,
                                        use_delta=mode in ("delta", "binary-delta", "binary-dense"),
                                        binary_payload=mode.startswith("binary-"),
                                        compact_binary_delta=mode == "binary-dense")


def _load_dataset(args):
    resolver = getattr(args, "input_resolver", None)
    kwargs = {} if resolver is None else {"input_resolver": resolver}
    bars, script, symbol, timeframe, pin = load_ahv(args.fixtures, args.extension, args.source, **kwargs)
    return bars, script, symbol, timeframe, pin


def _timing(start, cpu):
    return {"wall_seconds": perf_counter() - start, "cpu_seconds": process_time() - cpu,
            "peak_rss_kib": getrusage(RUSAGE_SELF).ru_maxrss}


def oracle(args):
    """Generate seek hashes without creating or reading checkpoint files."""
    bars, script, symbol, timeframe, pin = _load_dataset(args)
    length = len(bars)
    if length < 7:
        raise ValueError("independent seek targets need at least seven bars")
    seed = getattr(args, "seed", 1910284519)
    rng = Random(seed)
    requested = [rng.randrange(1, length + 1) for _ in range(850)]
    for unused in range(30):
        begin = rng.randrange(1, length - 5)
        requested.extend(range(begin, begin + 5))
    positions = set(requested) | set(targets(length)) | {length}
    p = PineReplaySession(bars, [script], symbol=symbol, timeframe=timeframe, max_checkpoints=0)
    start, cpu = perf_counter(), process_time()
    hashes = {}
    for target in sorted(positions):
        f = p.seek(target)
        if p.checkpoint_restore_status != ("active", 0):
            raise ValueError("continuous oracle unexpectedly restored from a checkpoint")
        hashes[str(target)] = state_sha(p, f, script.key, ledger=target == length)
    book = p._engine[0][1].broker
    return _timing(start, cpu) | {"source_sha": pin, "bars": length, "expected": hashes,
            "targets": requested, "seed": seed, "closed": len(book.closed_trades),
            "fills": len(book.fills)}


def build(args):
    bars, script, symbol, timeframe, pin = _load_dataset(args)
    length = len(bars)
    with _layout(args.store, length, args.mode) as index:
        p = PineReplaySession(bars, [script], symbol=symbol, timeframe=timeframe,
                              max_checkpoints=0, checkpoint_store=index,
                              _omit_intermediate_output=getattr(args, "omit_intermediate_output", False))
        route = p._provenance_digest(None)
        expected = [*range(args.stride, length, args.stride), length]
        if index.candidates(route, length):
            raise ValueError("benchmark requires an empty index")
        start, cpu = perf_counter(), process_time()
        results = []
        phases = Counter()
        direct_capture = getattr(args, "binary_capture", None)
        for cursor in expected:
            seek_wall, seek_cpu = perf_counter(), process_time()
            frame = p.seek(cursor)
            phases["causal_advance_wall_seconds"] += perf_counter() - seek_wall
            phases["causal_advance_cpu_seconds"] += process_time() - seek_cpu
            if p.checkpoint_restore_status != ("active", 0) or frame.cursor != cursor:
                raise ValueError("test index did not originate from contiguous causal execution")
            before, before_cpu = perf_counter(), process_time()
            try:
                writer = (None if direct_capture is None else
                          lambda root, **kw: direct_capture(root, index.max_raw_bytes, **kw))
                graph = capture(cursor, p._engine, p._rows, binary_encoder=writer)
                copy_wall, copy_cpu = perf_counter(), process_time()
                phases["capture_wall_seconds"] += copy_wall - before
                phases["capture_cpu_seconds"] += copy_cpu - before_cpu
                if writer is None:
                    index.put(route, cursor, graph)
                else:
                    index._put_binary_tape(route, cursor, graph)
                phases["pack_write_wall_seconds"] += perf_counter() - copy_wall
                phases["pack_write_cpu_seconds"] += process_time() - copy_cpu
                receipt = index.last_put | {
                    "encode_cpu_seconds": copy_cpu - before_cpu,
                    "write_cpu_seconds": process_time() - copy_cpu,
                    "encode_write_wall_seconds": perf_counter() - before}
            except (CheckpointError, OSError) as err:
                receipt = {"storage_rejection": str(err)}
            results.append({"cursor": cursor} | receipt)
            if cursor == length or not (len(results) % 25):
                print(f"{args.stride}/{args.mode}: {cursor}/{length}", file=sys.stderr, flush=True)
        book = p._engine[0][1].broker
        positions = index.candidates(route, length)
        return _timing(start, cpu) | {
            "mode": args.mode, "stride": args.stride, "source_sha": pin, "route": route,
            "bars": length, "budget_bytes": index.max_bytes, "pack_budget": index.max_entries,
            "max_pack_bytes": index.max_file_bytes, "retained_anchors": len(positions),
            "last_retained_anchor": positions[0] if positions else 0,
            "exact_disk_bytes": sum(fi.stat().st_size for fi in args.store.glob("*.tlp")),
            "rejections": sum("storage_rejection" in r for r in results),
            "evictions": sum(r.get("evicted_packs", 0) for r in results),
            "full_record_bytes": sum(r.get("full_record_bytes", 0) for r in results),
            "actual_record_bytes": sum(r.get("stored_record_bytes", 0) for r in results),
            "shared_raw_bytes": sum(r.get("copied_bytes", 0) for r in results),
            "closed": len(book.closed_trades), "fills": len(book.fills),
            "build_phases": dict(phases), "write_trace": results, "positions": positions}


def sweep(args):
    """Pass each closed capture to each requested layout without duplicate evaluation."""
    bars, script, symbol, timeframe, pin = _load_dataset(args)
    length = len(bars)
    requested = tuple((int(spacing), kind) for spacing, kind in
                      (value.split(":") for value in args.layout))
    if len(set(requested)) != len(requested):
        raise ValueError("duplicate Replay analysis layout")
    args.store.mkdir(mode=0o700, parents=False, exist_ok=False)
    expected = json.loads(args.oracle.read_text())
    if expected["source_sha"] != pin:
        raise ValueError("continuous oracle source does not match sweep source")
    p = PineReplaySession(bars, [script], symbol=symbol, timeframe=timeframe, max_checkpoints=0)
    route = p._provenance_digest(None)
    stats = defaultdict(list)
    start, cpu = perf_counter(), process_time()
    with ExitStack() as stack:
        paths = {layout: args.store / f"{layout[0]}-{layout[1]}" for layout in requested}
        layouts = {layout: stack.enter_context(_layout(path, length, layout[1]))
                   for layout, path in paths.items()}
        # Spacings are not necessarily multiples; each layout must see
        # its exact independent positions despite sharing causal execution.
        targets = sorted({length}.union(*(range(spacing, length, spacing)
                                          for spacing, _ in requested)))
        for observed, target in enumerate(targets, 1):
            frame = p.seek(target)
            graph = capture(target, p._engine, p._rows)
            for (spacing, kind), layout in layouts.items():
                if target % spacing and target != length:
                    continue
                wall_at, cpu_at = perf_counter(), process_time()
                try:
                    layout.put(route, target, graph)
                    receipt = layout.last_put.copy()
                except (CheckpointError, OSError) as err:
                    receipt = {"storage_rejection": str(err)}
                stats[(spacing, kind)].append({"cursor": target} | receipt | {
                    "write_wall_seconds": perf_counter() - wall_at, "write_cpu_seconds": process_time() - cpu_at})
            if observed % 25 == 0 or target == length:
                print(f"layout sweep: {target}/{length}", file=sys.stderr, flush=True)
        if state_sha(p, frame, script.key, ledger=True) != expected["expected"][str(length)]:
            raise ValueError("sweep terminal state differs from continuous oracle")
        summaries = {}
        for (spacing, kind), layout in layouts.items():
            detail = stats[(spacing, kind)]
            durable = layout.candidates(route, length)
            summaries[f"{spacing}_{kind}"] = {
                "attempted_anchors": len(detail), "retained_anchors": len(durable),
                "first_retained_anchor": min(durable, default=0), "budget_bytes": layout.max_bytes,
                "exact_disk_bytes": sum(q.stat().st_size for q in paths[(spacing, kind)].glob("*.tlp")),
                "storage_cpu_seconds": sum(r["write_cpu_seconds"] for r in detail),
                "storage_wall_seconds": sum(r["write_wall_seconds"] for r in detail),
                "pack_evictions": sum(r.get("evicted_packs", 0) for r in detail),
                "full_record_bytes": sum(r.get("full_record_bytes", 0) for r in detail),
                "stored_record_bytes": sum(r.get("stored_record_bytes", 0) for r in detail),
                "shared_raw_bytes": sum(r.get("copied_bytes", 0) for r in detail),
                "trace": detail,
            }
    book = p._engine[0][1].broker
    return _timing(start, cpu) | {
        "source_sha": pin, "bars": length, "closed": len(book.closed_trades), "fills": len(book.fills),
        "scope": "captures shared; storage/write cost per layout, not isolated full builds or ABBA",
        "layouts": summaries,
    }



def _additional_cohorts(paths, first_oracle, *, pin, length, previous=None):
    """Validate independent named cohorts before opening the checkpoint store."""
    compared = dict(first_oracle["expected"])
    old_positions = set(targets(length)) | set(first_oracle["targets"])
    if previous is not None:
        compared.update(previous["expected"])
        old_positions.update(previous["targets"])
    for n, path in enumerate(paths, 1):
        candidate = json.loads(path.read_text())
        requested = candidate.get("targets")
        expected = candidate.get("expected")
        if (candidate.get("source_sha") != pin or candidate.get("bars") != length
                or not isinstance(requested, list) or not 1000 <= len(requested) <= 2000
                or any(type(t) is not int or not 1 <= t <= length for t in requested)
                or not isinstance(expected, dict)
                or any(str(t) not in expected for t in requested)
                or any(expected[k] != v for k, v in compared.items() if k in expected)
                or len(set(requested) - old_positions) < 1000):
            raise ValueError("invalid additional independent causal cohort")
        compared.update(expected)
        old_positions.update(requested)
        yield from ((t, f"additional_independent_{n}", candidate) for t in requested)

def _seek_tail(traces):
    # Preserve every slow transition in the count, even when the receipt's
    # diagnostic detail is bounded. Ordinals refer to the unfiltered suite.
    ranked = sorted(enumerate(traces, 1), key=lambda pair: (-pair[1]["wall_seconds"], pair[0]))
    return {
        "at_least_one_second": sum(row["wall_seconds"] >= 1 for row in traces),
        "top": [
            {"ordinal": ordinal, "kind": row["kind"], "processed": row["processed"],
             "wall_seconds": row["wall_seconds"], "cpu_seconds": row["cpu_seconds"],
             **({"instrumented": row["instrumented"]} if "instrumented" in row else {})}
            for ordinal, row in ranked[:_TAIL_DETAIL]
        ],
    }


def seek(args):
    started, cpu = perf_counter(), process_time()
    bars, script, symbol, timeframe, pin = _load_dataset(args)
    expected = json.loads(args.oracle.read_text())
    if expected["source_sha"] != pin:
        raise ValueError("continuous oracle source does not match benchmark source")
    length = len(bars)
    if expected.get("bars", length) != length or len(expected["targets"]) < args.additional:
        raise ValueError("continuous oracle lacks the requested sequence")
    requested = [(t, "legacy", expected) for t in targets(length)]
    requested += [(t, "independent", expected) for t in expected["targets"][:args.additional]]
    another = getattr(args, "new_oracle", None)
    successor = None
    if another is not None:
        successor = json.loads(another.read_text())
        if (successor["source_sha"] != pin or successor.get("bars", length) != length or
                len(successor["targets"]) != 1000 or successor["targets"] == expected["targets"] or
                any(successor["expected"][k] != v for k, v in expected["expected"].items()
                    if k in successor["expected"])):
            raise ValueError("second independent oracle is inconsistent or repeats the original sequence")
        requested += [(t, "new_independent", successor) for t in successor["targets"]]
    more = getattr(args, "additional_oracle", ())
    if len(more) > 2:
        raise ValueError("too many acceptance cohorts")
    requested.extend(_additional_cohorts(more, expected, pin=pin, length=length, previous=successor))
    if any(type(t) is not int or not 1 <= t <= length for t, _, _ in requested):
        raise ValueError("Replay oracle target outside authorized fixtures")
    with ExitStack() as stack:
        index = stack.enter_context(_layout(args.store, length, args.mode))
        measure = getattr(args, "measure_transition", None)
        progress = getattr(args, "progress", None)
        journal = None
        if progress is not None:
            fd = os.open(progress, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600)
            journal = stack.enter_context(os.fdopen(fd, "w", encoding="utf-8"))
        session = PineReplaySession(bars, [script], symbol=symbol, timeframe=timeframe,
                                    max_checkpoints=args.memory, checkpoint_store=index,
                                    _omit_intermediate_output=getattr(args, "omit_intermediate_output", False))
        provenance = session._provenance_digest(None)
        anchors = set(index.candidates(provenance, length))
        if len(anchors) < 2:
            raise ValueError("seek benchmark has no meaningful index")
        cold = _timing(started, cpu)
        started, cpu = perf_counter(), process_time()
        history, stamps, traces, detailed = set(), sha256(), [], []
        for step, (target, cohort, oracle_result) in enumerate(requested, 1):
            prior = session.cursor
            with (measure() if measure is not None else nullcontext()) as diagnostic:
                a, b = perf_counter(), process_time()
                frame = session.seek(target)
                wall, elapsed_cpu = perf_counter() - a, process_time() - b
            result = state_sha(session, frame, script.key, ledger=target == length)
            if result != oracle_result["expected"][str(target)]:
                raise ValueError(f"seek changed output at {target}")
            tier, rejected = session.checkpoint_restore_status
            if rejected:
                raise ValueError(f"seek rejected validated anchor at {target}")
            stamps.update(result.encode("ascii"))
            kind = ("exact_restore" if tier == "disk" and not frame.processed_bars else
                    "arbitrary_indexed" if tier == "disk" else
                    "unindexed_origin" if tier == "origin" else "active_or_memory")
            traces.append({"target": target, "prior": prior, "anchor": frame.checkpoint_cursor,
                           "processed": frame.processed_bars, "tier": tier, "kind": kind,
                           "nominal_anchor": target in anchors,
                           "first_visit": target not in history, "backward": target < prior,
                           "wall_seconds": wall, "cpu_seconds": elapsed_cpu, "cohort": cohort,
                           "state_sha256": result})
            if diagnostic is not None:
                rank = (wall, -step)
                # Do not retain 4,170 per-move phase dicts: doing so would
                # perturb the very allocation/GC tail this probe explains.
                if len(detailed) < _TAIL_DETAIL:
                    heappush(detailed, rank)
                    traces[-1]["instrumented"] = diagnostic
                elif rank > detailed[0]:
                    _, dropped = heapreplace(detailed, rank)
                    traces[-dropped - 1].pop("instrumented")
                    traces[-1]["instrumented"] = diagnostic
            if journal is not None:
                lab_detail = {"instrumented": diagnostic} if diagnostic is not None else {}
                journal.write(json.dumps({"verified_step": step, "expected_steps": len(requested)}
                                         | traces[-1] | lab_detail) + "\n")
                journal.flush()
            history.add(target)
            if not step % 100:
                print(f"verified {step}/{len(requested)}", file=sys.stderr, flush=True)
        groups = defaultdict(list)
        for entry in traces:
            latency = entry["wall_seconds"]
            groups[entry["kind"]].append(latency)
            groups["first_visit" if entry["first_visit"] else "revisited"].append(latency)
            if entry["backward"]:
                groups["backward"].append(latency)
            groups[entry["cohort"]].append(latency)
            if entry["cohort"] != "legacy" and not entry["nominal_anchor"] and entry["tier"] == "disk":
                groups[entry["cohort"] + "_nonanchor_disk"].append(latency)
        return _timing(started, cpu) | {
            "actions": len(traces), "matched": len(traces), "output_sha256": stamps.hexdigest(),
            "source_sha": pin, "mode": args.mode, "provenance": provenance,
            "cold_start": cold, "index_anchors": len(anchors),
            "tiers": Counter(r["tier"] for r in traces),
            "max_seconds": max(r["wall_seconds"] for r in traces),
            "reevaluated_bars": sum(r["processed"] for r in traces),
            "latency": _latency([r["wall_seconds"] for r in traces]),
            "groups": {name: _latency(samples) | {"max_seconds": max(samples)}
                       for name, samples in sorted(groups.items())},
            "tail": _seek_tail(traces),
            "trace": traces}


def _build_with_diagnostics(args):
    """Build-only lab adapter. Does not change the signed format or its validation."""
    import tempfile
    from unittest.mock import patch
    import pine_replay_checkpoint_segments as segments
    from pine_replay_checkpoint_codec import check_cancelled

    samples = {}
    def timed(name, function):
        metric = samples.setdefault(name, [0, 0.0, 0.0])
        def wrapped(*positional, **keywords):
            start, cpu = perf_counter(), thread_time()
            try:
                return function(*positional, **keywords)
            finally:
                metric[0] += 1
                metric[1] += perf_counter() - start
                metric[2] += thread_time() - cpu
        return wrapped

    with ExitStack() as stack:
        direct = getattr(args, "native_capture", False)
        if args.native_encode or direct:
            from replay_lab.termux_native_tape import _compile
            source = Path(__file__).with_name("replay_lab") / "native_tape.c"
            destination = Path(stack.enter_context(tempfile.TemporaryDirectory()))
            native = _compile(source, destination, host_smoke=True)
            def encode(graph, limit, *, cancelled=None):
                return native.encode(graph, limit, CheckpointError,
                                     None if cancelled is None else lambda: check_cancelled(cancelled))
            if direct:
                from pine_replay_checkpoint_codec import _BY_CLASS, _decimal, ref_type
                from pine_ta_window import TAScalarWindow
                from collections import deque
                from decimal import Decimal
                from types import MappingProxyType
                local_types = (MappingProxyType, deque, TAScalarWindow, Decimal)
                def take(root, limit, *, cancelled=None):
                    return native.capture_binary(
                        root, limit, CheckpointError,
                        None if cancelled is None else lambda: check_cancelled(cancelled),
                        _BY_CLASS, local_types, _decimal, ref_type)
                args.binary_capture = take
                stack.callback(delattr, args, "binary_capture")
            else:
                stack.enter_context(patch.object(segments, "encode_binary", encode))
        if args.profile_pack:
            for name in ("encode_binary", "compress", "_index_base_chunks", "_delta_against_chunks"):
                stack.enter_context(patch.object(segments, name, timed(name, getattr(segments, name))))
            owner = segments.ReplayCheckpointSegmentStore
            for name in ("_write_atomic", "_known_packs", "_manifest", "_read_at"):
                stack.enter_context(patch.object(owner, name, timed(name, getattr(owner, name))))
        result = build(args)
    return result | {"encoder": "native_capture_lab" if direct else "native_lab" if args.native_encode else "python",
                     "pack_profile_cumulative": {
                         name: dict(calls=n, wall_seconds=wall, thread_cpu_seconds=cpu)
                         for name, (n, wall, cpu) in samples.items()}}


if __name__ == "__main__":
    parser = ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    for action in ("oracle", "build", "seek", "sweep"):
        command = commands.add_parser(action)
        for name in ("fixtures", "extension", "source"):
            command.add_argument(name, type=Path)
        if action != "oracle":
            command.add_argument("store", type=Path)
            if action != "sweep":
                command.add_argument("--mode", choices=("delta", "full", "binary-delta", "binary-full", "binary-dense"), default="delta")
        if action == "oracle":
            command.add_argument("--seed", type=int, default=1910284519)
        if action == "build":
            command.add_argument("--stride", choices=SPACINGS, type=int, required=True)
            encoding = command.add_mutually_exclusive_group()
            encoding.add_argument("--native-encode", action="store_true",
                                  help="encode the Python graph in C; binary layouts only")
            encoding.add_argument("--native-capture", action="store_true",
                                  help="capture directly to the existing binary tape in C; lab only")
            command.add_argument("--profile-pack", action="store_true",
                                 help="add cumulative CPU and wall measurements by pack operation")
        elif action == "seek":
            command.add_argument("--oracle", type=Path, required=True)
            command.add_argument("--new-oracle", type=Path)
            command.add_argument("--additional-oracle", type=Path, action="append", default=[],
                                 help="a continuous oracle with at least 1000 novel cursor positions")
            command.add_argument("--progress", type=Path, help="write validated partial timing rows only to a new owner-only file")
            command.add_argument("--additional", type=int, choices=range(1001), metavar="0..1000", default=1000)
            command.add_argument("--memory", type=int, choices=range(9), default=0)
        elif action == "sweep":
            command.add_argument("--oracle", type=Path, required=True)
            command.add_argument("--layout", action="append", required=True,
                                 choices=[f"{spacing}:{kind}" for spacing in SPACINGS for kind in ("delta", "full", "binary-delta", "binary-full", "binary-dense")])
    args = parser.parse_args()
    if args.command == "build" and (args.native_encode or args.native_capture) and not args.mode.startswith("binary-"):
        parser.error("native build accelerators require a binary layout")
    print(json.dumps({"build": _build_with_diagnostics, "oracle": oracle, "seek": seek, "sweep": sweep}[args.command](args), sort_keys=True))
