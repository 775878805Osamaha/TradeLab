"""Deterministic owner-run development desk. Not an LLM or live order router."""
import argparse
from collections import Counter
from dataclasses import asdict
from datetime import datetime, timezone
from hashlib import sha256
import json
import os
from pathlib import Path
from time import perf_counter

from access_policy import READ_SCOPES, ROLE_NAMES, permits
from breakout_run import encode
from desk_portfolio import PortfolioInput, run_diagnostic, write_report
from portfolio_research import AllocationBlocked
from research_knowledge import load_for_role
from pipeline import digest
from indicator_reference import run_reference
from local_worker import LocalLab
from lab import POLICY, Idea
from market_data import Dataset, MarketBar, load_dataset
from warehouse import DevelopmentApproval, Warehouse

ROUTES = {
    "chief_of_staff": ["development_cycle_control"],
    "market_scout": ["indicator_reference"],
    "strategy_researcher": ["offline_development_queue", "pinned_knowledge_receipt"],
    "independent_validator": ["separate_owner_judge_only", "development_preflight_receipt"],
    "strategy_optimizer": ["chronological_grid_rank"],
    "portfolio_manager": ["research_allocation_only"],
    "risk_officer": ["isolated_paper_risk_only", "development_policy_attestation"],
    "execution_trader": ["owner_approved_paper_broker_only", "offline_routing_attestation"],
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
                      study_bars, performance_assumptions=None, portfolio_inputs=(), diverse_research=False,
                      portfolio_benchmark_only=False, portfolio_historical_tail=False, portfolio_risk_attribution=False,
                      research_index=None):
    """Run only a new, authorized development cycle with no credential inputs."""
    if set(ROUTES)!=set(ROLE_NAMES):
        raise RuntimeError("role route registry is out of sync")
    if portfolio_risk_attribution and (not portfolio_benchmark_only or not portfolio_inputs):
        raise AllocationBlocked("risk attribution requires an explicit portfolio benchmark")
    if portfolio_historical_tail and (not portfolio_benchmark_only or not portfolio_inputs):
        raise AllocationBlocked("historical loss tail requires an explicit portfolio benchmark")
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
    if research_index is not None:
        index_path, index_sha = research_index
        index = load_for_role(index_path,index_sha,"strategy_researcher")
        event("strategy_researcher","pinned_knowledge_receipt","observation",{
            "index_sha256":index_sha,"revision":index["revision"],"strategies":len(index["strategies"]),
            "example_programs":len(index["examples"]),"policy_mutations":0,
            "instructions_executed":False,"status":"untrusted_research_reference_only"})
    diverse = None
    if diverse_research:
        from research_families import development_families
        diverse = development_families(Dataset(exact,data.receipt),study_bars)
        if (diverse["data_receipt"]!=data.receipt or diverse["selected"] is not None
                or diverse["risk_approval"] is not False or diverse["live_trading"] is not False):
            raise RuntimeError("additional family results exceeded development scope")
        family_payload = _canonical(diverse).encode() + b"\n"
        with (root/"research-families.json").open("xb") as f:
            f.write(family_payload)
            f.flush()
            os.fsync(f.fileno())
    event("strategy_researcher","offline_development_queue","executed",
          {"job_id":job,"families":report["independent_strategy_families"]+
                  (diverse["independent_strategy_families"] if diverse else 0),
           "variants":report["variants_tested"]+(diverse["variants_tested"] if diverse else 0),
           "additional_family_report_sha256":sha256(family_payload).hexdigest() if diverse else None})
    event("strategy_optimizer","chronological_grid_rank","executed",
          {"method":"grid_search","train_passed":report["train_passed"],
           "tested_on_validation":len(report["candidates"]),
           "validation_passed":report["validation_passed"],
           "additional_families_validation_passed":diverse["validation_passed"] if diverse else None})
    reasons=Counter(code for study in (report,diverse) if study is not None
                    for row in study["candidates"] for code in row["validation"]["reasons"])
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
    if portfolio_inputs:
        try:
            allocation = run_diagnostic(
                PortfolioInput(csv, manifest, approved_sha256, approved_manifest_sha256),
                portfolio_inputs, study_bars=study_bars, benchmark_only=portfolio_benchmark_only,
                historical_tail=portfolio_historical_tail, risk_attribution=portfolio_risk_attribution)
        except (ImportError, AllocationBlocked, OSError, ValueError) as exc:
            # Do not log raw platform errors, filesystem paths, or supplied manifests.
            event("portfolio_manager","research_allocation_only","blocked",{
                "reason":"portfolio_dependency_unavailable" if isinstance(exc, ImportError)
                         else "portfolio_input_or_solver_rejected"})
        else:
            receipt_digest = write_report(allocation, root/"portfolio.json")
            event("portfolio_manager","research_allocation_only","executed",{
                  "result_sha256":receipt_digest,"allocation_mode":("equal_weight_reference_only" if portfolio_benchmark_only
                                     else "diagnostic_only"),
                  "final_holdout_used":False,"execution_allowed":False})
    else:
        event("portfolio_manager","research_allocation_only","blocked",
              {"reason":"no_portfolio_requested_from_development_cycle"})
    if diverse is not None:
        # Observe the three boundaries without activating those roles. Actual
        # risk approval/submission and the final-data process stay separate.
        event("independent_validator","development_preflight_receipt","observation",{
            "development_report_sha256":digest(diverse),
            "validation_survivors":diverse["validation_passed"],
            "requires_separate_owner_process":True,"final_data_read":False})
        same_policy = all(item["policy"] == asdict(POLICY) for item in (report,diverse))
        if not same_policy or any(item["risk_approval"] is not False for item in (report,diverse)):
            raise RuntimeError("development result does not respect fixed risk boundaries")
        event("risk_officer","development_policy_attestation","observation",{
            "policy_sha256":digest(asdict(POLICY)),"same_as_existing_policy":True,
            "risk_approval":False})
        if (any(permits("execution_trader", key) for key in READ_SCOPES)
                or any(item["execution"]!="offline_only" or item["live_trading"] is not False
                       for item in (report,diverse))):
            raise RuntimeError("unexpected route or grant in an offline development cycle")
        event("execution_trader","offline_routing_attestation","observation",{
            "queue":"offline_development","execution_allowed":False,"orders_submitted":0})
    # These remain explicitly separate; this process cannot read final data
    # or approve or submit orders.
    for role, action, reason in (
        ("independent_validator","separate_owner_judge_only",
         "no_finalist" if not (report["selected"] or (diverse and diverse["validation_passed"]))
         else "requires_separate_judge_process"),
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
    parser.add_argument("--portfolio-source", action="append", nargs=4, default=[],
                        metavar=("CSV", "MANIFEST", "CSV_SHA256", "MANIFEST_SHA256"),
                        help="optional synchronized owner-pinned development CSV; repeat per extra source")
    parser.add_argument("--portfolio-benchmark-only", action="store_true",
                        help="run the fixed equal-weight reference without the optional solver")
    parser.add_argument("--diverse-research", action="store_true",
                        help="evaluate additional predeclared families on approved development data only")
    parser.add_argument("--portfolio-risk-attribution", action="store_true",
                        help="report variance, drawdown contributions and recovery for each development window")
    parser.add_argument("--portfolio-historical-tail", action="store_true",
                        help="add loss VaR and expected shortfall to the fixed portfolio reference")
    parser.add_argument("--research-index", nargs=2, metavar=("PATH", "SHA256"),
                        help="optional owner-pinned citation catalog; no strategy selection")
    o=parser.parse_args()
    if (o.report_periods_per_year is None)!=(o.report_annual_risk_free is None):
        parser.error("both performance conventions must be explicit")
    if o.portfolio_benchmark_only and not o.portfolio_source:
        parser.error("--portfolio-benchmark-only requires --portfolio-source")
    if o.portfolio_risk_attribution and not o.portfolio_benchmark_only:
        parser.error("--portfolio-risk-attribution requires --portfolio-benchmark-only")
    if o.portfolio_historical_tail and not o.portfolio_benchmark_only:
        parser.error("--portfolio-historical-tail requires --portfolio-benchmark-only")
    perf=((o.report_periods_per_year,o.report_annual_risk_free)
          if o.report_periods_per_year is not None else None)
    result=development_cycle(o.csv,o.manifest,o.new_root,approved_sha256=o.source_sha256,
                             approved_manifest_sha256=o.manifest_sha256,study_bars=o.study_bars,
                             performance_assumptions=perf, diverse_research=o.diverse_research,
                             research_index=o.research_index,
                             portfolio_benchmark_only=o.portfolio_benchmark_only,
                             portfolio_historical_tail=o.portfolio_historical_tail,
                             portfolio_risk_attribution=o.portfolio_risk_attribution,
                             portfolio_inputs=tuple(PortfolioInput(Path(csv), Path(meta), a, b)
                                                    for csv, meta, a, b in o.portfolio_source))
    print(_canonical({k:result[k] for k in ("scope","roles_executed","roles_blocked",
                                            "job_id","validation_passed","elapsed_ms")}))


if __name__=="__main__":
    main()
