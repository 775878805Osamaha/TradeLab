"""Deterministic owner-run development desk. Not an LLM or live order router."""
import argparse
from collections import Counter
from datetime import datetime, timezone
from hashlib import sha256
import json
import os
from pathlib import Path
from time import perf_counter

from access_policy import ROLE_NAMES
from breakout_run import encode
from indicator_reference import run_reference
from local_worker import LocalLab
from lab import Idea
from market_data import Dataset, MarketBar, load_dataset
from warehouse import DevelopmentApproval, Warehouse

ROUTES = {
    "chief_of_staff": ["development_cycle_control"],
    "market_scout": ["indicator_reference"],
    "strategy_researcher": ["offline_development_queue"],
    "independent_validator": ["separate_owner_judge_only"],
    "strategy_optimizer": ["chronological_grid_rank"],
    "portfolio_manager": ["research_allocation_only"],
    "risk_officer": ["isolated_paper_risk_only"],
    "execution_trader": ["owner_approved_paper_broker_only"],
    "performance_analyst": ["real_equity_reference_report"],
    "learning_agent": ["development_rejection_diagnostics"],
    "data_engineer": ["audited_development_archive"],
    "infrastructure_engineer": ["local_job_reconciliation"],
    "quant_auditor": ["source_and_result_reconciliation"],
}


def _utc_now():
    return datetime.now(timezone.utc).isoformat()


def _canonical(value):
    return json.dumps(value,ensure_ascii=False,allow_nan=False,default=encode,sort_keys=True)


def verify_audit(path, expected_head):
    # Hash chain detects modification/truncation when head is pinned by the
    # owner. It is not a signature against privileged rewrites of both files.
    head="0"*64
    for n,line in enumerate(Path(path).read_text(encoding="utf-8").splitlines(),1):
        row=json.loads(line)
        this=row.pop("object_sha256",None)
        if (row["previous_sha256"]!=head or row["seq"]!=n
                or this!=sha256(_canonical(row).encode()).hexdigest()):
            raise ValueError("desk audit sequence or hash mismatch")
        head=this
    if head!=expected_head:
        raise ValueError("desk audit head does not match owner pin")
    return head


def development_cycle(csv, manifest, new_root, *, approved_sha256, approved_manifest_sha256,
                      study_bars, performance_assumptions=None):
    """Run only a new, authorized development cycle with no credential inputs."""
    if set(ROUTES)!=set(ROLE_NAMES):
        raise RuntimeError("role route registry is out of sync")
    root=Path(new_root)
    root.mkdir(mode=0o700,exist_ok=False)
    start=perf_counter()
    events=[]
    allowed={"observation","executed","blocked"}
    def event(role, action, state, result):
        if action not in ROUTES[role] or state not in allowed:
            raise RuntimeError("invalid desk capability")
        body={"seq":len(events)+1,"previous_sha256":events[-1]["object_sha256"] if events else "0"*64,
              "role":role,"action":action,"state":state,"observed_at":_utc_now(),"result":result}
        body["object_sha256"]=sha256(_canonical(body).encode()).hexdigest()
        events.append(body)
        with (root/"audit.jsonl").open("a",encoding="utf-8") as out:
            out.write(_canonical(body)+"\n")
            out.flush()
            os.fsync(out.fileno())

    data=load_dataset(csv,manifest)
    approval=DevelopmentApproval(approved_sha256,approved_manifest_sha256,study_bars)
    warehouse=Warehouse(root/"archive")
    content=warehouse.publish_development(csv,manifest,approval=approval)
    event("data_engineer","audited_development_archive","executed",{
        "data":data.receipt["sha256"],"archive_receipt":content["receipt_sha256"],
        "closed_bars":len(data.bars)})
    recovered=warehouse.query(approved_sha256,limit=len(data.bars),
                              expected_receipt_sha256=content["receipt_sha256"])
    exact=tuple(MarketBar(x[0],*x[2:],x[1]) for x in recovered)
    if exact!=data.bars:
        raise RuntimeError("archive round-trip does not match original input")
    check=run_reference(Dataset(exact,data.receipt),period=14)
    event("market_scout","indicator_reference","executed",check)
    if any(r["status"]!="match" for r in check["indicators"].values()):
        event("chief_of_staff","development_cycle_control","blocked",
              {"reason":"indicator_reference_not_verified"})
        raise RuntimeError("indicator reference gate blocked this research cycle")

    lab=LocalLab(root/"jobs")
    job=lab.enqueue_development("approved-offline-cycle",csv,manifest,study_bars)
    if lab.once()!=job:
        raise RuntimeError("worker did not execute the expected job")
    state=lab.queue.status(job)
    if state["state"]!="completed":
        raise RuntimeError("worker did not produce a completed report")
    # This reconstructs state from the durable store, not in-memory claims.
    restored=LocalLab(root/"jobs")
    if restored.once() or restored.queue.status(job)!=state:
        raise RuntimeError("reopened queue duplicated or changed a completed job")
    event("infrastructure_engineer","local_job_reconciliation","executed",
          {"job_id":job,"recovered_state":"completed","pending_duplicate":False})

    report=json.loads(restored.get(state["result_sha256"]))
    if (report["data_receipt"]!=data.receipt or report["queue_job_id"]!=job
            or report["risk_approval"] is not False or report["live_trading"] is not False):
        raise RuntimeError("research report is not bound to expected scope")
    event("quant_auditor","source_and_result_reconciliation","executed",
          {"dataset_sha256":approved_sha256,"result_sha256":state["result_sha256"],
           "provenance":data.receipt["provenance"],"archive_rows_exact":True})
    event("strategy_researcher","offline_development_queue","executed",
          {"job_id":job,"families":report["independent_strategy_families"],
           "variants":report["variants_tested"]})
    event("strategy_optimizer","chronological_grid_rank","executed",
          {"method":"grid_search","train_passed":report["train_passed"],
           "tested_on_validation":len(report["candidates"]),
           "validation_passed":report["validation_passed"]})

    reasons=Counter(code for row in report["candidates"]
                    for code in row["validation"]["reasons"])
    event("learning_agent","development_rejection_diagnostics","executed",{
        "reasons":dict(sorted(reasons.items())),
        "next_experiment":"collect_more_development_bars_before_any_selection"
            if any(r.startswith("sample_below_") for r in reasons)
            else "review_observed_reject_reasons_before_proposing_change",
        "changes_applied":False,"final_data_read":False})
    if performance_assumptions is not None:
        from performance import from_simulation, write_arabic_html, write_csv
        periods_per_year, annual_risk_free = performance_assumptions
        # A fixed, predeclared reporting diagnostic, never the test winner.
        observed=from_simulation(Dataset(exact,data.receipt),Idea(5,15,.001),
                    periods_per_year=periods_per_year,annual_risk_free=annual_risk_free)
        if observed["source_sha256"]!=approved_sha256:
            raise RuntimeError("performance reference source differs")
        with (root/"performance.json").open("x",encoding="utf-8") as file:
            file.write(_canonical(observed)+"\n")
        write_arabic_html(observed,root/"performance.ar.html")
        write_csv(observed,root/"performance.csv")
        event("performance_analyst","real_equity_reference_report",
              "executed" if observed["status"]=="verified" else "blocked",
              {"status":observed["status"],"source_sha256":observed["source_sha256"],
               "reference":observed["reference"],"equity_sha256":observed["equity_sha256"],
               "model":"fixed_diagnostic_only_no_strategy_approval"})
    else:
        event("performance_analyst","real_equity_reference_report","blocked",
              {"reason":"standalone_report_requires_explicit_equity_model"})
    # Each remains explicitly blocked or separate; never report a fake agent
    # action or give the development process a way to submit an order.
    for role, action, reason in (
        ("independent_validator","separate_owner_judge_only",
         "no_finalist" if not report["selected"] else "requires_separate_judge_process"),
        ("portfolio_manager","research_allocation_only","no_portfolio_requested_from_development_cycle"),
        ("risk_officer","isolated_paper_risk_only","no_paper_decision_requested"),
        ("execution_trader","owner_approved_paper_broker_only","blocked_in_development_process"),
    ):
        event(role,action,"blocked",{"reason":reason})
    event("chief_of_staff","development_cycle_control","executed",{
        "outcome":"development_cycle_complete","live_trading":False,"paper_execution":False})
    summary={"scope":"owner_run_offline_development_only","data_receipt":data.receipt,
             "events":events,"registered_roles":len(ROUTES),
             "audit_head_sha256":verify_audit(root/"audit.jsonl",events[-1]["object_sha256"]),
             "roles_executed":len({e["role"] for e in events if e["state"]=="executed"}),
             "roles_blocked":len({e["role"] for e in events if e["state"]=="blocked"}),
             "window":report["development_window"],"job_id":job,
             "result_sha256":state["result_sha256"],
             "validation_passed":report["validation_passed"],
             "final_holdout_opened":False,"live_trading":False,
             "elapsed_ms":(perf_counter()-start)*1000}
    with (root/"cycle.json").open("x",encoding="utf-8") as f:
        f.write(_canonical(summary)+"\n")
    return summary


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    for name in ("csv","manifest","new_root"):
        parser.add_argument(name,type=Path)
    parser.add_argument("--source-sha256",required=True)
    parser.add_argument("--manifest-sha256",required=True)
    parser.add_argument("--study-bars",required=True,type=int)
    parser.add_argument("--report-periods-per-year",type=int)
    parser.add_argument("--report-annual-risk-free",type=float)
    o=parser.parse_args()
    if (o.report_periods_per_year is None)!=(o.report_annual_risk_free is None):
        parser.error("both performance conventions must be explicit")
    perf=((o.report_periods_per_year,o.report_annual_risk_free)
          if o.report_periods_per_year is not None else None)
    result=development_cycle(o.csv,o.manifest,o.new_root,approved_sha256=o.source_sha256,
                             approved_manifest_sha256=o.manifest_sha256,study_bars=o.study_bars,
                             performance_assumptions=perf)
    print(_canonical({k:result[k] for k in ("scope","roles_executed","roles_blocked",
                                            "job_id","validation_passed","elapsed_ms")}))


if __name__=="__main__":
    main()
