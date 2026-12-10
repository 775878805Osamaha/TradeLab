"""Run a local multi-process acceptance gate on one official public development archive.

This is an operator's test, not a new scheduler or permissions configuration.
There is no access to any holdout, account, network service or real order.
"""
import argparse
from collections import Counter
from datetime import timezone, datetime
from hashlib import sha256
import json
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory
from time import perf_counter

from local_worker import LocalLab
from offline_vnpy_stage11 import disable_network
from research_process_recovery_stage13 import clean_environment, prepare, receipt


def _child(root):
    disable_network()
    worker = LocalLab(root)
    if sys.stdin.buffer.read(1) != b"G":
        raise ValueError("missing local concurrency gate")
    completed = []
    while True:
        job = worker.once()
        if not job:
            break
        completed.append(job)
    print(json.dumps(completed), flush=True)


def audit(archive_dir, acquired_utc, *, jobs=8, workers=4):
    if sys.platform != "linux" or not 2 <= workers <= 4 or not workers <= jobs <= 16:
        raise ValueError("Linux and bounded worker/job counts required")
    acquired = datetime.fromisoformat(acquired_utc)
    if acquired.utcoffset() != timezone.utc.utcoffset(None):
        raise ValueError("expected an explicit UTC archive-provenance timestamp")
    with TemporaryDirectory(prefix="tradelab-research-concurrency-") as d:
        base = Path(d)
        csv, meta, planned, provenance = prepare(base, archive_dir, acquired_utc)
        lab = LocalLab(base / "shared-worker")
        requested = {}
        for i in range(jobs):
            name = f"stage18-public-btc-development-{i}"
            key = lab.enqueue_development(name, csv, meta, planned)
            if lab.enqueue_development(name, csv, meta, planned) != key:
                raise RuntimeError("duplicate request generated a second job identity")
            requested[key] = name
        start = perf_counter()
        procs = []
        try:
            for _ in range(workers):
                process = subprocess.Popen(
                    [sys.executable, str(Path(__file__).resolve()), "--worker", str(lab.root)],
                    stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                    env=clean_environment(),
                )
                procs.append(process)
            for p in procs:
                p.stdin.write(b"G")
                p.stdin.close()
                p.stdin = None
            runs = []
            for p in procs:
                out, err = p.communicate(timeout=90)
                if p.returncode or len(out) > 4096:
                    raise RuntimeError("isolated public research worker failed") from None
                runs.append(json.loads(out))
        finally:
            for p in procs:
                if p.poll() is None:
                    p.kill()
                    p.communicate(timeout=5)
        if Counter(x for batch in runs for x in batch) != Counter(requested.keys()):
            raise RuntimeError("duplicate, unclaimed or unaudited completion")
        if sum(bool(batch) for batch in runs) < 2:
            raise RuntimeError("test did not exercise multiple workers")
        reports = []
        for key, name in requested.items():
            status, content, report, events = receipt(lab, key)
            if (lab.enqueue_development(name, csv, meta, planned) != key or
                    events != [(0, "queued"), (1, "claimed"), (1, "completed")] or
                    status["result_sha256"] != sha256(content).hexdigest()):
                raise RuntimeError("duplicate or missing queue audit edge")
            reports.append({
                "job": key, "sha256": status["result_sha256"], "audit": events,
                "variants": report["variants_tested"], "validation_passed": report["validation_passed"],
            })
        return dict(scope="development-only public Binance frozen input, network-disabled workers",
                    provenance=provenance, jobs=jobs, workers=workers,
                    worker_completed=[len(run) for run in runs], wall_seconds=perf_counter() - start,
                    risk_approval=False, holdout_opened=False, real_orders=0, results=reports)


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("path", type=Path)
    p.add_argument("--acquired-utc")
    p.add_argument("--worker", action="store_true", help=argparse.SUPPRESS)
    args = p.parse_args()
    if args.worker:
        _child(args.path)
    else:
        if args.acquired_utc is None:
            p.error("--acquired-utc is required")
        print(json.dumps(audit(args.path, args.acquired_utc), indent=2, sort_keys=True))


if __name__ == "__main__":
    main()
