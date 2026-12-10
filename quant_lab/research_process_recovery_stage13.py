"""Actual SIGKILL recovery witness for the existing offline LocalLab worker."""
from __future__ import annotations

import argparse
from dataclasses import asdict
from datetime import datetime, timezone
from hashlib import sha256
import json
import os
from pathlib import Path
import select
import signal
import subprocess
import sys
from tempfile import TemporaryDirectory
from time import perf_counter, sleep, time

from jobs import Lease, StaleLease
from local_worker import LocalLab
from long_binance_research import SOURCE, _manifest, _month_bounds, read_checked_zip
from market_data import load_dataset


SYMBOL, FRAME, MONTH = "BTCUSDT", "1h", "2025-01"
ARCHIVE = f"{SYMBOL}-{FRAME}-{MONTH}"
REQUEST = "stage13-public-jan-btc-development-crash"
STAGES = ("after_claim", "after_artifact_sync")
LEASE_SECONDS = 2
REQUIRED_DEVELOPMENT_BARS = 595


def canonical(value):
    return json.dumps(value, sort_keys=True, separators=(",", ":"), allow_nan=False).encode()


def prepare(folder, archive_folder, acquired_utc):
    source, zipped_sha = read_checked_zip(archive_folder, ARCHIVE)
    start, end = _month_bounds(MONTH)
    rows = source.splitlines(keepends=True)
    planned = int((end-start).total_seconds()/3600)
    if len(rows) != planned or planned*4//5 != REQUIRED_DEVELOPMENT_BARS:
        raise ValueError("unexpected official public archive shape")
    subset = b"".join(rows[:REQUIRED_DEVELOPMENT_BARS])
    csv, meta = folder/"development.csv", folder/"development.json"
    with csv.open("xb") as f:
        f.write(subset)
    with meta.open("xb") as f:
        # Pin an explicit acquisition timestamp supplied on this run. The
        # reproducibility gate compares every worker with this identical file.
        f.write(canonical(_manifest(SYMBOL, FRAME, subset, acquired_utc)))
    data = load_dataset(csv, meta)
    if len(data.bars) != REQUIRED_DEVELOPMENT_BARS or data.bars[0].time != start:
        raise ValueError("public development audit failed")
    return csv, meta, planned, {
        "archive_sha256": zipped_sha, "archive_uri":f"{SOURCE}/{SYMBOL}/{FRAME}/{ARCHIVE}.zip",
        "acquired_utc":acquired_utc, "source_bars": planned, "development_bars": len(data.bars),
        "excluded_public_rows": planned-len(data.bars), "source_sha256": data.receipt["sha256"],
        "manifest_sha256":data.receipt["manifest_sha256"],
        "first_close": data.bars[0].close_time.isoformat(),
        "last_close": data.bars[-1].close_time.isoformat(),
    }


def clean_environment():
    clean = {k: os.environ[k] for k in ("PATH", "PYTHONPATH", "LANG") if k in os.environ}
    clean.update(PYTHONHASHSEED="0", PYTHONDONTWRITEBYTECODE="1")
    return clean


def child(root, stage):
    # Deny native and Python network IO before any job work. This also denies
    # exec syscall from inside the external worker process.
    from offline_vnpy_stage11 import disable_network
    disable_network()
    lab=LocalLab(root)
    if stage == "normal":
        print(lab.once() or "", flush=True)
        return
    if stage == "recover_held":
        def controlled_handler(lease):
            print(json.dumps({"job":lease.job_id,"generation":lease.generation}),flush=True)
            if sys.stdin.buffer.read(1) != b"Y":
                raise RuntimeError("recovery gate protocol aborted")
            return lab.run_development(lease)
        print(lab.queue.run_one({"development":controlled_handler},lease_seconds=900) or "",flush=True)
        return
    if stage not in STAGES:
        raise ValueError("unknown controlled fault")
    lease = lab.queue.claim(LEASE_SECONDS,kinds=("development",))
    if lease is None:
        raise RuntimeError("fault worker did not claim a development job")
    result = lab.run_development(lease) if stage == "after_artifact_sync" else None
    # Local owner-only IPC: never include lease credentials in a saved receipt.
    print(json.dumps({"lease":asdict(lease),"artifact":result},allow_nan=False),flush=True)
    # Block before queue completion until the parent actually kills this PID.
    # EOF without SIGKILL is still never a queue commit.
    sys.stdin.buffer.read(1)
    raise SystemExit(2)


def command(root, stage):
    return [sys.executable,str(Path(__file__).resolve()),"--internal-child",stage,str(root)]


def read_fault(root, stage):
    p = subprocess.Popen(command(root,stage),stdin=subprocess.PIPE,stdout=subprocess.PIPE,
                         stderr=subprocess.PIPE,encoding="utf-8",env=clean_environment())
    try:
        ready,_,_=select.select([p.stdout],[],[],40)
        if not ready:
            raise TimeoutError("fault worker did not reach the kill point")
        msg=p.stdout.readline(4097)
        if not msg or len(msg)>=4097:
            raise RuntimeError("fault worker produced no or excessive evidence")
        observed=json.loads(msg)
        if p.poll() is not None:
            raise RuntimeError("fault worker unexpectedly exited before SIGKILL")
    finally:
        if p.poll() is None:
            p.kill()
        _, _ = p.communicate(timeout=10)
    if p.returncode != -signal.SIGKILL:
        raise RuntimeError("fault worker did not receive SIGKILL")
    return Lease(**observed["lease"]), observed["artifact"]


def run_normal(root):
    p=subprocess.run(command(root,"normal"),check=True,capture_output=True,encoding="utf-8",
                     timeout=60,env=clean_environment())
    return p.stdout.strip() or None


def fenced_restart(lab, old, artifact_digest):
    """Try generation-one publication while generation two is still active."""
    p = subprocess.Popen(command(lab.root,"recover_held"),stdin=subprocess.PIPE,
                         stdout=subprocess.PIPE,stderr=subprocess.PIPE,encoding="utf-8",
                         env=clean_environment())
    try:
        ready,_,_=select.select([p.stdout],[],[],40)
        if not ready:
            raise TimeoutError("restart did not reach held generation-two lease")
        msg=p.stdout.readline(4097)
        if not msg or len(msg)>=4097 or json.loads(msg)!={"job":old.job_id,"generation":2}:
            raise RuntimeError("restart failed to claim generation two")
        current=lab.queue.status(old.job_id)
        if current["state"]!="running" or current["generation"]!=2:
            raise RuntimeError("expected a live generation-two worker")
        try:
            lab.queue.complete(old,artifact_digest)
        except StaleLease:
            pass
        else:
            raise AssertionError("old lease bypassed the generation-two fence")
        out,_=p.communicate("Y",timeout=60)
        if p.returncode or out.strip()!=old.job_id:
            raise RuntimeError("generation-two worker did not complete")
    finally:
        if p.poll() is None:
            p.kill()
            p.communicate(timeout=10)


def receipt(lab, key):
    status=lab.queue.status(key)
    if status["state"] != "completed":
        raise RuntimeError("research job was not completed")
    content=lab.get(status["result_sha256"])
    report=json.loads(content)
    if (report["queue_job_id"]!=key or report["execution"] != "offline_only"
            or report["risk_approval"] is not False or report["live_trading"] is not False):
        raise RuntimeError("worker result outside the expected offline scope")
    events=lab.queue.audit(key)
    if sum(x["event"]=="completed" for x in events)!=1:
        raise RuntimeError("each run must have exactly one completion commit")
    return status, content, report, [(x["generation"],x["event"]) for x in events]


def run(archives, *, acquired_utc=None):
    if sys.platform!="linux":
        raise RuntimeError("requires Linux SIGKILL, select and seccomp")
    acquired_utc = acquired_utc or datetime.now(timezone.utc).isoformat()
    if datetime.fromisoformat(acquired_utc).utcoffset()!=timezone.utc.utcoffset(None):
        raise ValueError("acquisition timestamp must be explicit UTC")
    start=perf_counter()
    with TemporaryDirectory(prefix="omx-stage13-recovery-") as tmp:
        folder=Path(tmp)
        csv,meta,planned,provenance=prepare(folder,archives,acquired_utc)
        base=LocalLab(folder/"clean")
        key=base.enqueue_development(REQUEST,csv,meta,planned)
        if run_normal(base.root)!=key:
            raise RuntimeError("clean worker did not run the expected job")
        base_status, base_bytes, base_report, base_events=receipt(base,key)
        scenarios=[]
        for stage in STAGES:
            then=perf_counter()
            failed=LocalLab(folder/stage)
            if failed.enqueue_development(REQUEST,csv,meta,planned)!=key:
                raise RuntimeError("identical input must use same job identity")
            old, orphan=read_fault(failed.root,stage)
            before=failed.queue.status(key)
            if old.generation!=1 or before["state"]!="running" or before["result_sha256"] is not None:
                raise RuntimeError("fault did not leave one uncommitted generation")
            if stage=="after_artifact_sync" and (orphan is None or failed.get(orphan)!=base_bytes):
                raise RuntimeError("expected verified orphaned deterministic artifact")
            if stage=="after_claim" and orphan is not None:
                raise RuntimeError("claim-only crash should not publish an artifact")
            # Use the real SQLite lease clock. Never change production timeout
            # defaults; this isolated fault injector uses a short lease.
            expiry=old.expires_at-time()
            if expiry>LEASE_SECONDS+.25:
                raise RuntimeError("lease wall clock moved backwards")
            sleep(max(0.,expiry)+.04)
            fenced_restart(failed,old,base_status["result_sha256"])
            final, recovered, observed, events=receipt(failed,key)
            try:
                failed.queue.complete(old,final["result_sha256"])
            except StaleLease:
                pass
            else:
                raise AssertionError("generation-1 worker was allowed to publish")
            if (final["generation"]!=2 or recovered!=base_bytes or
                    failed.enqueue_development(REQUEST,csv,meta,planned)!=key or
                    run_normal(failed.root) is not None):
                raise RuntimeError("restart or duplicate handling differs")
            scenarios.append({"stage":stage,"exit_signal":"SIGKILL","generation":final["generation"],
                "abandoned_artifact_verified":orphan is not None,"stale_completion_rejected":True,"stale_rejected_while_gen2_active":True,
                "duplicate_reopen_no_work":True,"report_byte_identical_to_clean":True,
                "audit_events":events,"result_sha256":final["result_sha256"],"wall_seconds":perf_counter()-then})
        return dict(scope="public Binance development worker; real subprocess kill",provenance=provenance,
                    job_id=key, clean_audit_events=base_events, clean_result_sha256=base_status["result_sha256"],
                    scenario_results=scenarios, variants=base_report["variants_tested"],
                    validation_passed=base_report["validation_passed"],
                    reserved_holdout_read=False, real_orders_submitted=False,
                    wall_seconds=perf_counter()-start)


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("path",type=Path)
    p.add_argument("--acquired-utc",help="pin the actual evidence acquisition epoch for byte-for-byte reruns")
    p.add_argument("--internal-child",choices=("normal","recover_held",*STAGES),help=argparse.SUPPRESS)
    args=p.parse_args()
    if args.internal_child:
        child(args.path,args.internal_child)
    else:
        print(json.dumps(run(args.path,acquired_utc=args.acquired_utc),indent=2,sort_keys=True,allow_nan=False))


if __name__=="__main__":
    main()
