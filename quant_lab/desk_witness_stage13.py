"""Verify the thirteen-role offline desk twice on fixed public development inputs."""
from __future__ import annotations

import argparse
from collections import defaultdict
from hashlib import sha256
from importlib.metadata import version
import json
import os
from pathlib import Path
import sys
from tempfile import TemporaryDirectory
from time import perf_counter

from long_binance_research import _manifest, read_checked_zip
from market_data import load_dataset
from offline_vnpy_stage11 import disable_network
from research_process_recovery_stage13 import canonical


ROOT = Path(__file__).resolve().parent
SYMBOLS=("BTCUSDT","ETHUSDT","SOLUSDT")
MONTH="2025-01"
FRAME="1h"
PLANNED=744
EXPECTED_DEV=595
KNOWLEDGE_SHA256="733df7371900ed2e56c2319d4e5119ecc56bd14d8071f933e1f80c39db6fc3e8"
PROTECTED=frozenset({"independent_validator","risk_officer","execution_trader"})
ROLE_PERFORMANCE=("performance_analyst","real_equity_reference_report")
ROLE_PORTFOLIO=("portfolio_manager","research_allocation_only")


def prepare(base, archives, acquired):
    from desk_portfolio import PortfolioInput
    dataset_input=[]
    lineage={}
    for symbol in SYMBOLS:
        raw, zipped=read_checked_zip(archives,f"{symbol}-{FRAME}-{MONTH}")
        rows=raw.splitlines(keepends=True)
        if len(rows)!=PLANNED:
            raise ValueError("expected complete January hourly archive")
        csv, meta=base/f"{symbol}.csv",base/f"{symbol}.json"
        prefix=b"".join(rows[:EXPECTED_DEV])
        csv.write_bytes(prefix)
        meta.write_bytes(canonical(_manifest(symbol,FRAME,prefix,acquired)))
        native=load_dataset(csv,meta)
        if len(native.bars)!=EXPECTED_DEV:
            raise ValueError("dataset was not restricted to development bars")
        owner=native.receipt
        lineage[symbol]={"archive_sha256":zipped,"data_sha256":owner["sha256"],
                         "manifest_sha256":owner["manifest_sha256"],"bars":owner["bar_count"],
                         "public_tail_not_evaluated":PLANNED-EXPECTED_DEV}
        dataset_input.append(PortfolioInput(csv,meta,owner["sha256"],owner["manifest_sha256"]))
    return dataset_input,lineage


def verify(data, folder):
    # Independent replay of the existing audit chain against the returned head;
    # both are local, not an externally signed trust assertion.
    from desk_runtime import verify_audit
    from access_policy import ROLE_NAMES
    if verify_audit(folder/"audit.jsonl",data["audit_head_sha256"])!=data["audit_head_sha256"]:
        raise RuntimeError("deserialized desk audit head mismatch")
    if data["registered_roles"]!=13 or data["final_holdout_opened"] or data["live_trading"]:
        raise RuntimeError("desk exceeded the approved offline scope")
    state=defaultdict(set)
    body=[]
    actions={}
    for e in data["events"]:
        state[e["role"]].add(e["state"])
        result=dict(e["result"])
        # Only wall-time observations are excluded. Keep exact statuses,
        # indicator comparisons and all provenance/execution digests.
        for k in ("comparison_ms","elapsed_ms"):
            result.pop(k,None)
        actions[(e["role"],e["action"])]=result
        body.append({"role":e["role"],"action":e["action"],"state":e["state"],"result":result})
    done={r for r,s in state.items() if "executed" in s}
    stopped={r for r,s in state.items() if "blocked" in s}
    if (set(state)!=set(ROLE_NAMES) or done!=set(ROLE_NAMES)-PROTECTED or stopped!=PROTECTED
            or any(state[r]!={"observation","blocked"} for r in PROTECTED)):
        raise RuntimeError("actual routes did not complete the expected 10 + 3 scope")
    risk=actions[("risk_officer","development_policy_attestation")]
    if (actions[("execution_trader","offline_routing_attestation")]["orders_submitted"]!=0
            or actions[("independent_validator","development_preflight_receipt")]["final_data_read"]
            or risk["risk_approval"] or not risk["same_as_existing_policy"]):
        raise RuntimeError("held-out data or unapproved order/risk operation")
    p=folder/"performance.json"
    performance=json.loads(p.read_bytes())
    if (p.stat().st_size<=0 or performance["status"]!="verified" or not performance["parity"]
            or any(v["status"]!="match" for v in performance["parity"].values())
            or performance["equity_sha256"]!=actions[ROLE_PERFORMANCE]["equity_sha256"]):
        raise RuntimeError("performance evidence failed scope or parity")
    rp=(folder/"portfolio.json").read_bytes()
    portfolio=json.loads(rp)
    if (sha256(rp).hexdigest()!=actions[ROLE_PORTFOLIO]["result_sha256"]
            or portfolio["execution_allowed"] or portfolio["risk_approval"] or portfolio["final_holdout_used"]
            or portfolio["evaluation"]["weights_refit"]):
        raise RuntimeError("portfolio evidence failed scope or source binding")
    return dict(semantic_sha256=sha256(canonical(body)).hexdigest(),events=len(body),roles_executed=len(done),
                blocked_roles=sorted(stopped),policy_unchanged=True, live_or_paper_orders=0,
                audit_head_sha256=data["audit_head_sha256"], job_result_sha256=data["result_sha256"],
                strategy_group=actions[("strategy_researcher","offline_development_queue")],
                performance_metrics=len(performance["parity"]),performance_equity_sha256=performance["equity_sha256"],
                performance_state=performance["status"], portfolio_fit_sha256=portfolio["train"]["fit_sha256"],
                portfolio_hold_forward_sha256=portfolio["evaluation"]["evaluation_sha256"],
                portfolio_weights=portfolio["group_weights"],elapsed_ms=data["elapsed_ms"])


def run(archive_root, acquired):
    if sys.platform!="linux":
        raise RuntimeError("Linux seccomp required")
    lock=disable_network()
    from desk_runtime import development_cycle
    now=perf_counter()
    with TemporaryDirectory(prefix="omx-desk-stage13-") as scratch:
        parent=Path(scratch)
        mpl=parent/"mpl"
        mpl.mkdir()
        # Do not reuse user plotting/cache state.
        prior=os.environ.get("MPLCONFIGDIR")
        os.environ["MPLCONFIGDIR"]=str(mpl)
        try:
            inputs,lineage=prepare(parent,archive_root,acquired)
            primary,*other=inputs
            knowledge=ROOT/"knowledge"/"awesome-claude-trading.json"
            pinned=(knowledge,KNOWLEDGE_SHA256)
            results=[]
            for i in range(2):
                folder=parent/f"cycle{i}"
                observed=development_cycle(primary.csv,primary.manifest,folder,
                  approved_sha256=primary.csv_sha256,approved_manifest_sha256=primary.manifest_sha256,
                  study_bars=PLANNED,performance_assumptions=(8760,0.),
                  portfolio_inputs=other,diverse_research=True,research_index=pinned)
                results.append(verify(observed,folder))
        finally:
            if prior is None:
                os.environ.pop("MPLCONFIGDIR",None)
            else:
                os.environ["MPLCONFIGDIR"]=prior
    if results[0]["semantic_sha256"]!=results[1]["semantic_sha256"]:
        raise RuntimeError("desk semantic receipt did not reproduce across independent cycles")
    return dict(scope="owner-run historical research diagnostics only",seccomp=lock,
                sources=lineage, roles=13, results=results,
                versions={x:version(x) for x in ("duckdb","TA-Lib","QuantStats","skfolio","numpy","pandas")},
                reserved_holdout_read=False,wall_seconds=perf_counter()-now)


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("archives",type=Path)
    p.add_argument("--acquired-utc",required=True)
    args=p.parse_args()
    print(json.dumps(run(args.archives,args.acquired_utc),indent=2,sort_keys=True,allow_nan=False))


if __name__=="__main__":
    main()
