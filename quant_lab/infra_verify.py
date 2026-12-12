"""Reproduce a development-only integration check, never an operating schedule."""
import argparse
from datetime import datetime, timedelta, timezone
from importlib.metadata import version
import json
from pathlib import Path
import platform
import resource
from time import perf_counter, process_time

from breakout_run import encode
from indicator_reference import run_reference
from local_worker import LocalLab
from market_data import Dataset, MarketBar, load_dataset
from scheduler import ResearchSchedule
from warehouse import DevelopmentApproval, Warehouse


def verify(csv, manifest, root, *, expected_sha, manifest_sha, study_bars):
    root=Path(root)
    root.mkdir(mode=0o700,exist_ok=False)
    timings={}
    cpu=process_time()
    start=perf_counter()
    data=load_dataset(csv,manifest)
    timings["audit_csv_ms"]=(perf_counter()-start)*1000
    if data.receipt["sha256"]!=expected_sha or data.receipt["manifest_sha256"]!=manifest_sha:
        raise ValueError("operator approval does not match input source/manifest")
    wh=Warehouse(root/"warehouse")
    start=perf_counter()
    receipt=wh.publish_development(csv,manifest,
        approval=DevelopmentApproval(expected_sha,manifest_sha,study_bars))
    timings["publish_parquet_ms"]=(perf_counter()-start)*1000

    start=perf_counter()
    read=wh.query(expected_sha,limit=len(data.bars),expected_receipt_sha256=receipt["receipt_sha256"])
    timings["query_verified_parquet_ms"]=(perf_counter()-start)*1000
    exact=tuple(MarketBar(o,op,h,lo,cl,v,c) for o,c,op,h,lo,cl,v in read)
    if exact!=data.bars:
        raise ValueError("archived candles differ from audited source")
    # Calculation consumes the verified DuckDB result, not a separate feed.
    refs=run_reference(Dataset(exact, data.receipt),period=14)
    if any(x["status"]!="match" for x in refs["indicators"].values()):
        raise ValueError("one or more tested indicators failed reference parity")

    lab=LocalLab(root/"research")
    seed=lab.enqueue_development("infra-verified-development",csv,manifest,study_bars)
    start=perf_counter()
    if lab.once()!=seed:
        raise RuntimeError("could not execute the audited seed job")
    timings["developer_worker_ms"]=(perf_counter()-start)*1000
    status=lab.queue.status(seed)
    original=json.loads(lab.get(status["result_sha256"]))
    if original["data_receipt"]!=data.receipt:
        raise ValueError("worker receipt differs from reference checkout")

    # Advance a fixture clock only: verifies durable enqueue after restart,
    # not overnight operation. Does not start deployment or recurring jobs.
    test_clock=datetime(2026,12,9,4,59,59,tzinfo=timezone.utc)
    dispatcher=ResearchSchedule(lab.root,clock=lambda:test_clock)
    slot=dispatcher.register("infra-smoke",seed,hour=8,minute=0)
    due=datetime.fromtimestamp(slot["next_due"],timezone.utc)
    if due!=test_clock+timedelta(seconds=1):
        raise RuntimeError("Asia/Aden 08:00 doesn't map to expected UTC")
    restarted=ResearchSchedule(lab.root,clock=lambda:due)
    start=perf_counter()
    [next_job]=restarted.tick(due)
    if restarted.tick(due) or lab.once()!=next_job:
        raise RuntimeError("duplicate slot or scheduled worker did not run")
    timings["enqueue_and_scheduled_worker_ms"]=(perf_counter()-start)*1000
    scheduled=json.loads(lab.get(lab.queue.status(next_job)["result_sha256"]))
    tracked=("data_receipt","selected","variants_tested","train_passed","validation_passed")
    if any(scheduled[k]!=original[k] for k in tracked):
        raise ValueError("same-input scheduled recheck changed result")
    # Do not leave a running or armed schedule in the report sandbox.
    restarted.set_enabled("infra-smoke",False)
    timings["process_cpu_ms"]=(process_time()-cpu)*1000
    return {"status":"passed","scope":"local_development_replay_not_deployment",
            "python":platform.python_version(),"platform":platform.machine(),
            "operating_system":platform.system(),
            "packages":{x:version(x) for x in ("APScheduler","duckdb","TA-Lib","numpy")},
            "archive":receipt,"indicator_reference":refs,"timings_ms":timings,
            "peak_rss_reported_by_os":resource.getrusage(resource.RUSAGE_SELF).ru_maxrss,
            "rss_unit":"bytes" if platform.system()=="Darwin" else "KiB",
            "source_candles_match_exactly":True,"variants_tested":original["variants_tested"],
            "variants_per_second_including_worker_overhead":original["variants_tested"]*1000/timings["developer_worker_ms"],
            "candidate_count":original["validation_passed"],
            "schedule":{"zone":"Asia/Aden","test_due_utc":due.isoformat(),
                        "idempotent_recheck":True,"disabled_after_test":True,
                        "seed_job_id":seed,"scheduled_job_id":next_job,
                        "audit":restarted.audit("infra-smoke")},
            "live_trading":False,"cloud_running":False}


def main():
    p=argparse.ArgumentParser(description=__doc__)
    for k in ("csv","manifest","new_private_root"):
        p.add_argument(k,type=Path)
    p.add_argument("--source-sha256",required=True)
    p.add_argument("--manifest-sha256",required=True)
    p.add_argument("--study-bars",required=True,type=int)
    args=p.parse_args()
    r=verify(args.csv,args.manifest,args.new_private_root,
             expected_sha=args.source_sha256,manifest_sha=args.manifest_sha256,
             study_bars=args.study_bars)
    target=args.new_private_root/"verification.json"
    with target.open("x",encoding="utf-8") as out:
        json.dump(r,out,indent=2,allow_nan=False,default=encode)
    print(json.dumps({"status":r["status"],"timings_ms":r["timings_ms"],
                      "packages":r["packages"],"verified_report_path":str(target)},indent=2))


if __name__=="__main__":
    main()
