"""Run and reopen the owner-local development Desk journey. Never creates orders."""
import argparse
from hashlib import sha256
import json
import re

import desk_agent_ablation
import desk_agent_session
from history_engine.backtest import BacktestCancelled
from intent_backtest import execute, read_report
from local_worker import LocalLab
from pipeline import canonical
from research_worker_lease import ResearchWorkerBusy, own_research_worker

_SCHEMA = "tradelab.quant.desk-agent-journey.v1"
_BLOCKED = {"qualification": False, "holdout_read": False, "risk_approval": False,
            "paper_eligible": False, "execution_allowed": False, "live_order_authority": False}
_MAX_REPORT = 32768


def _hash(blob):
    return sha256(blob).hexdigest()


def _verify_comparison(raw, session):
    report = json.loads(raw)
    context = session["context"]
    if (canonical(report).encode() != raw or report.get("schema") != "tradelab.quant.desk-agent-ablation.v1"
            or report.get("scope") != "owner_local_development_comparison_only"
            or report.get("role_model") != "deterministic_training_policies_not_language_agents"
            or report.get("experiment_sha256") != context["experiment_sha256"]
            or report.get("development_data_sha256") != context["data_sha256"]
            or report.get("symbol") != context["symbol"] or report.get("timeframe") != context["timeframe"]
            or any(report.get(k) is not False for k in
                   ("qualification", "holdout_read", "paper_eligible", "execution_allowed",
                    "live_order_authority", "external_model_used", "registered_strategy_executed"))):
        raise ValueError("comparison does not match the research-only journey")
    return report


def read(lab, session_id):
    """Recover the journey from local checkpoints without recomputing evidence."""
    session = desk_agent_session.read(lab, session_id)
    if session is None:
        return None
    with lab.queue._transaction() as db:
        table = db.execute(
            "SELECT 1 FROM sqlite_master WHERE type='table' AND name='desk_agent_journeys_v1'").fetchone()
        pointer = db.execute("SELECT digest FROM desk_agent_journeys_v1 WHERE session=?",
                             (session_id,)).fetchone() if table else None
    comparison = None
    if pointer is not None:
        if session["state"] != "complete":
            raise ValueError("comparison cannot precede completed agent session")
        comparison = _verify_comparison(lab.get(pointer[0], max_bytes=_MAX_REPORT), session)
    return {"schema": _SCHEMA,
            "state": ("complete" if pointer else "comparison_pending" if session["state"] == "complete"
                      else "session_" + session["state"]),
            "session": session,
            "comparison_sha256": pointer[0] if pointer else None,
            "comparison": comparison,
            "comparison_relation": "same_immutable_dataset_separate_fixed_research_strategy",
            **_BLOCKED}


def run(lab, intent, *, resume=None, timeout_seconds=20, cancelled=lambda: False, progress=lambda _: None):
    """Use one wall limit per stage. Phases acquire the existing lease separately."""
    if type(timeout_seconds) not in (int, float) or not 0 < timeout_seconds <= 30:
        raise ValueError("invalid Desk journey stage deadline")
    if not isinstance(intent, str) or not re.fullmatch("[0-9a-f]{64}", intent):
        raise ValueError("invalid Desk journey intent")
    if resume is not None:
        prior = read(lab, resume)
        if prior is None or prior["session"]["context"]["experiment_sha256"] != intent:
            raise ValueError("unknown Desk journey for this intent")
        if prior["state"] == "complete" or cancelled():
            return prior
        progress("agents")
        session = desk_agent_session.run(lab, intent, session_id=resume,
                                         timeout_seconds=timeout_seconds, cancelled=cancelled)
    else:
        if cancelled():
            raise ValueError("journey cancelled before preparation")
        # Explicitly activate the original Pine evaluator, never the job queue.
        # That evaluator retains its own existing stage resource limit.
        progress("pine")
        with own_research_worker(lab):
            if read_report(lab, intent) is None:
                execute(lab, intent, cancelled=cancelled)
        progress("agents")
        session = desk_agent_session.run(lab, intent, timeout_seconds=timeout_seconds,
                                         cancelled=cancelled)
    identifier = session["session_sha256"]
    prior = read(lab, identifier)
    if prior["state"] != "comparison_pending" or cancelled():
        return prior
    # Agent opinions cover the full development dataset but are not inputs to
    # the causal training-policy ablation. This avoids contaminating training.
    progress("comparison")
    try:
        comparison = desk_agent_ablation.compare_development(lab.root, intent,
                                                            timeout_seconds=timeout_seconds, cancelled=cancelled)
    except ResearchWorkerBusy:
        return {**prior, "retry_reason": "worker_busy"}
    except BacktestCancelled:
        return {**prior, "retry_reason": "comparison_deadline"}
    except ValueError:
        return {**prior, "retry_reason": "comparison_unavailable"}
    if cancelled():
        return {**prior, "retry_reason": "cancelled"}
    raw = comparison["body"].encode()
    if len(raw) > _MAX_REPORT or _hash(raw) != comparison["sha256"]:
        raise ValueError("invalid comparison fingerprint")
    _verify_comparison(raw, session)
    with lab.queue._transaction() as db:
        db.execute("""CREATE TABLE IF NOT EXISTS desk_agent_journeys_v1 (
                    session TEXT PRIMARY KEY NOT NULL, digest TEXT NOT NULL)""")
        row = db.execute("SELECT digest FROM desk_agent_journeys_v1 WHERE session=?",
                         (identifier,)).fetchone()
        if row is None:
            db.execute("INSERT INTO desk_agent_journeys_v1 VALUES (?,?)", (identifier, lab.put(raw)))
        elif row[0] != comparison["sha256"]:
            raise ValueError("journey evidence differs from its immutable comparison")
    return read(lab, identifier)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", required=True)
    sub = parser.add_subparsers(dest="command", required=True)
    play = sub.add_parser("run")
    play.add_argument("intent")
    play.add_argument("--resume")
    play.add_argument("--timeout", type=float, default=20)
    sub.add_parser("read").add_argument("session")
    args = parser.parse_args()
    try:
        lab = LocalLab(args.root)
        result = (run(lab, args.intent, resume=args.resume, timeout_seconds=args.timeout)
                  if args.command == "run" else read(lab, args.session))
    except (ValueError, OSError) as error:
        parser.exit(2, f"{error}\n")
    print(canonical(result))


if __name__ == "__main__":
    main()
