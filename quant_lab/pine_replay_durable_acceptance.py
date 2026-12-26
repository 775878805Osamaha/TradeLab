"""Owner-supplied frozen AHV10 benchmark for durable causal Replay.

Run 'index' on a new unique private directory and save its aggregate JSON.
Run 'restore' in a new Python process against the same private directory and
the aggregate expected digests. Output contains work metrics and hashes only.
"""
from argparse import ArgumentParser
from collections import Counter
from hashlib import sha256
import json
from math import ceil
from pathlib import Path
from random import Random
from resource import RUSAGE_SELF, getrusage
from statistics import median
import sys
from time import perf_counter, process_time

from ahv10_state_receipt import runtime_fingerprint
from pine_replay_acceptance import _digest, load_ahv
from pine_replay_checkpoint_store import ReplayCheckpointStore
from pine_replay_session import PineReplaySession
from runtime_probe.contract import encode, to_wire

STRIDE = 512


def targets(length):
    result = list(range(1, 129)) + [256, 255, 300, 1200, 1193, 3200, 3199, 6000,
                                     5999, 8200, 8193, 10000, 9997, length]
    rng = Random(167)
    result.extend(rng.randrange(length - 100, length + 1) for _ in range(28))
    return result


def state_sha(session, frame, key, *, ledger=False):
    _, tick, receipt = frame.scripts[0]
    parts = [_digest(tick, receipt, session.drawings(key)), session.tables(key)]
    if ledger:
        book = session._engine[0][1].broker
        parts.extend((book.closed_trades, book.fills))
    return sha256(encode(to_wire(parts))).hexdigest()


def _latency(samples):
    points = sorted(samples)
    return {"actions": len(points), "median_ms": median(points) * 1000,
            "p95_ms": points[ceil(.95 * len(points)) - 1] * 1000,
            "p99_ms": points[ceil(.99 * len(points)) - 1] * 1000}


def run(args):
    bars, script, symbol, timeframe, pin = load_ahv(args.fixtures, args.extension, args.source)
    length = len(bars)
    cursor_targets = targets(length)
    anchors = set(range(STRIDE, length, STRIDE)) | {length}
    start_open, start_cpu = perf_counter(), process_time()
    with ReplayCheckpointStore(args.store) as store:
        hot = args.memory_checkpoints if args.command == "restore" else 0
        session = PineReplaySession(bars, [script], symbol=symbol, timeframe=timeframe,
                                    max_checkpoints=hot, checkpoint_store=store)
        route = session._provenance_digest(None)
        setup_wall, setup_cpu = perf_counter() - start_open, process_time() - start_cpu
        common = {"source_sha256": pin, "runtime_fingerprint": runtime_fingerprint(),
                  "rows": length, "provenance_sha256": route, "targets": len(cursor_targets),
                  "setup_wall_seconds": setup_wall, "setup_cpu_seconds": setup_cpu,
                  "memory_checkpoint_limit": hot}
        start, start_cpu = perf_counter(), process_time()
        if args.command == "index":
            if store.candidates(route, length):
                raise ValueError("acceptance index requires a clean private directory for this route")
            expected, saved, evaluated = {}, {}, 0
            write_wall, write_cpu = 0.0, 0.0
            unique_targets = set(cursor_targets)
            for cursor in sorted(anchors | unique_targets):
                frame = session.seek(cursor)
                evaluated += frame.processed_bars
                if session.checkpoint_restore_status[0] != "active":
                    raise ValueError("index oracle unexpectedly loaded from an existing checkpoint")
                if cursor in unique_targets:
                    expected[str(cursor)] = state_sha(session, frame, script.key, ledger=cursor == length)
                if cursor in anchors:
                    before, cpu = perf_counter(), process_time()
                    saved[str(cursor)] = session.persist_checkpoint()
                    write_wall += perf_counter() - before
                    write_cpu += process_time() - cpu
                    print(f"indexed {cursor}/{length}", file=sys.stderr, flush=True)
            book = session._engine[0][1].broker
            if evaluated != length or store.candidates(route, length) != tuple(sorted(anchors, reverse=True)):
                raise ValueError("index build did not evaluate each bar once and retain every anchor")
            return common | {
                "scope": "exact causal frozen AHV10; monotonic index/oracle created from scratch with no existing checkpoint",
                "index_stride_bars": STRIDE, "indexed_positions": saved, "processed_bars": evaluated,
                "closed": len(book.closed_trades), "fills": len(book.fills),
                "index_disk_bytes": sum(saved.values()), "index_disk_cap_bytes": store.max_bytes,
                "index_wall_seconds": perf_counter() - start, "index_cpu_seconds": process_time() - start_cpu,
                "storage_wall_seconds": write_wall, "storage_cpu_seconds": write_cpu,
                "expected": expected, "peak_rss_kib": getrusage(RUSAGE_SELF).ru_maxrss,
            }
        expected = json.loads(args.expected.read_text())
        if (expected["provenance_sha256"] != route or expected["rows"] != length or
                expected["source_sha256"] != pin or expected["runtime_fingerprint"] != common["runtime_fingerprint"]):
            raise ValueError("index oracle provenance mismatch")
        digest = sha256()
        results = []
        high_water = 0
        for cursor in cursor_targets:
            before, cpu = perf_counter(), process_time()
            frame = session.seek(cursor)
            elapsed, cpu = perf_counter() - before, process_time() - cpu
            stamp = state_sha(session, frame, script.key, ledger=cursor == length)
            if expected["expected"][str(cursor)] != stamp:
                raise ValueError(f"indexed Replay state differs at bar {cursor}")
            tier, rejected = session.checkpoint_restore_status
            if rejected:
                raise ValueError("durable acceptance rejected an indexed checkpoint")
            group = "first_visit" if cursor > high_water else "revisit"
            high_water = max(high_water, cursor)
            digest.update(stamp.encode("ascii"))
            results.append({"cursor": cursor, "anchor": frame.checkpoint_cursor, "processed": frame.processed_bars,
                            "elapsed_seconds": elapsed, "cpu_seconds": cpu, "tier": tier, "category": group})
        measured = Counter(r["tier"] for r in results)
        if not measured["disk"]:
            raise ValueError("acceptance did not exercise durable restore")
        return common | _latency([r["elapsed_seconds"] for r in results]) | {
            "scope": "indexed actual causal AHV10 in a fresh process; not native TradingView Replay",
            "matched": len(results), "output_sha256": digest.hexdigest(),
            "processed_bars": sum(r["processed"] for r in results),
            "tiers": dict(measured), "elapsed_wall_seconds": perf_counter() - start,
            "elapsed_cpu_seconds": process_time() - start_cpu, "peak_rss_kib": getrusage(RUSAGE_SELF).ru_maxrss,
            "stratified": {category: _latency([r["elapsed_seconds"] for r in results if r["category"] == category])
                           for category in ("first_visit", "revisit")},
            "indexed_cold_targets": [r for r in results if r["cursor"] in (1200, 3200, 6000, 8200, 10000, length)
                                     and r["category"] == "first_visit"],
            "trace": results,
        }


if __name__ == "__main__":
    parser = ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    for action in ("index", "restore"):
        command = commands.add_parser(action)
        for name in ("fixtures", "extension", "source", "store"):
            command.add_argument(name, type=Path)
        if action == "restore":
            command.add_argument("--expected", type=Path, required=True)
            command.add_argument("--memory-checkpoints", type=int, choices=range(9), default=0)
    print(json.dumps(run(parser.parse_args()), indent=2, sort_keys=True))
