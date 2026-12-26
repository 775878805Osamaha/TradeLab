"""Explicit report-only Risk Officer follow-up, separate from the v1 timeline."""
import argparse
import json

from intent_risk_review import review
from pipeline import canonical
from role_runtime import read


def followup(lab, identifier, *, persist=False):
    timeline = read(lab, identifier)
    if timeline["state"] not in ("complete", "rejected"):
        raise ValueError("terminal research timeline required")
    if not any(stage["task"] == "compile_and_backtest" for stage in timeline["stages"]):
        raise ValueError("linked Pine disposition required")
    risk = review(lab, identifier, persist=persist)
    if risk is None:
        return None
    report = json.loads(risk["body"])
    return {
        "schema": "tradelab.quant.role-risk-followup.v1",
        "experiment_sha256": identifier,
        "timeline_terminal_sha256": timeline["stages"][-1]["evidence_sha256"],
        "role": "risk_officer",
        "task": "review_development_backtest",
        "decision": "blocked_no_authority",
        "risk_evidence": risk,
        "reason_codes": report["reason_codes"],
        "qualification": False,
        "paper_eligible": False,
    }


def main():
    from local_worker import LocalLab

    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", required=True)
    parser.add_argument("action", choices=("review", "read"))
    parser.add_argument("experiment_sha256")
    args = parser.parse_args()
    try:
        result = followup(LocalLab(args.root), args.experiment_sha256,
                          persist=args.action == "review")
    except (ValueError, OSError):
        parser.error("linked terminal development evidence unavailable")
    print(canonical(result))


if __name__ == "__main__":
    main()
