"""Project selected owner-local research evidence into the Quant Desk catalog.

No tasks are dispatched, no provider is called, and no artifact is created.
The existing seven-role v1 timeline is not changed.
"""
import argparse
from contextlib import contextmanager
import json
import os
from pathlib import Path
import re
import sqlite3
import stat

from intent_backtest import read_report
from local_worker import LocalLab
from pipeline import canonical
from role_market_scout import read_profile
from role_risk_followup import followup
from role_runtime import read

_ROLES = tuple(row.split("|", 1) for row in """
chief_quant|Chief Quant Agent
market_scout|Market Scout
technical_analysis|Technical Analysis
fundamental_analysis|Fundamental Analysis
order_flow|Order Flow
liquidation_analysis|Liquidation Analysis
market_sentiment|Market Sentiment
news_analysis|News Analysis
market_regime|Market Regime
forecasting|Forecasting
strategy_research|Strategy Research
factor_discovery|Factor Discovery
reinforcement_learning|Reinforcement Learning
market_structure|Market Structure
bull_researcher|Bull Researcher
bear_researcher|Bear Researcher
risk_management|Risk Management
portfolio_management|Portfolio Management
backtesting|Backtesting
strategy_optimization|Strategy Optimization
paper_execution|Paper Execution
exit_management|Exit Management
performance_evaluation|Performance Evaluation
strategy_auditor|Strategy Auditor
""".strip().splitlines())
# Functional assignments only: reuse the 24 roles, with no new authority.
_ONCHAIN_ASSIGNMENTS = (
    ("chief", ("chief_quant",), "decision_coordinator"),
    ("scout", ("market_scout",), "token_discovery"),
    ("rug", ("strategy_auditor", "fundamental_analysis"), "token_security"),
    ("whale", ("order_flow", "market_structure"), "holder_and_wallet_observation"),
    ("sniper", ("technical_analysis", "strategy_research"), "simulated_entry_proposal"),
    ("risk", ("risk_management",), "central_risk_review"),
    ("exit", ("exit_management",), "simulated_exit_proposal"),
    ("shill", ("market_sentiment", "news_analysis"), "source_and_sentiment_review"),
    ("signal", ("technical_analysis", "order_flow"), "existing_pine_signal"),
    ("journal", ("strategy_auditor", "performance_evaluation"), "decision_audit"),
)


def operational_capabilities():
    """Expose wiring targets, not agents, model results or permissions."""
    approved = {role for role, _ in _ROLES}
    if len(_ONCHAIN_ASSIGNMENTS) != len({row[0] for row in _ONCHAIN_ASSIGNMENTS}) or any(
            not roles or not set(roles) <= approved for _, roles, _ in _ONCHAIN_ASSIGNMENTS):
        raise RuntimeError("invalid operational assignment")
    return {
        "schema": "tradelab.quant.operational-capabilities.v1",
        "canonical_role_count": len(approved),
        "capabilities": [
            {"alias": alias, "roles": list(roles), "skill": skill, "version": 1,
             "status": "mapped_not_dispatched"}
            for alias, roles, skill in _ONCHAIN_ASSIGNMENTS
        ],
        "new_execution": False,
        "model_provider_used": False,
        "paper_eligible": False,
        "live_order_authority": False,
    }


_TASK_ROLES = {
    "development_timeline": ("chief_quant", "market_scout", "strategy_research"),
    "backtest_receipt": ("backtesting",),
    "terminal_risk_followup": ("risk_management",),
}
_TASK_ROLE_SET = frozenset(role for route in _TASK_ROLES.values() for role in route)
_TIMELINE_ROLES = {
    "chief_of_staff": "chief_quant",
    "market_scout": "market_scout",
    "strategy_researcher": "strategy_research",
}
_SHA = re.compile(r"[0-9a-f]{64}\Z")
_SCOPED_PHASES = (
    ("chief_of_staff", "verify_intent", ("accepted",)),
    ("market_scout", "inspect_confirmed_market", ("observed",)),
    ("strategy_researcher", "compile_and_backtest", ("BACKTESTED", "COMPILE_REJECTED", "BACKTEST_REJECTED")),
    ("strategy_researcher", "forward_development_diagnostic", ("DEVELOPMENT_DIAGNOSTIC", "DIAGNOSTIC_REJECTED")),
)


def _is_digest(value):
    return type(value) is str and _SHA.fullmatch(value) is not None


class _ReadOnlyLab:
    # Preserve the existing bounded, no-follow, content-verifying blob reader.
    get = LocalLab.get

    def __init__(self, root, connection):
        self.root, self.queue, self._connection = root, self, connection

    def strategy_registry(self):
        from strategy_registry import StrategyRegistry
        return StrategyRegistry(self, existing_only=True)

    @contextmanager
    def _transaction(self):
        # This view is already inside a transaction; nested existing readers
        # must see the same snapshot, not acquire independent write locks.
        yield self._connection


@contextmanager
def _open_existing(root):
    root = Path(root)
    mode = root.lstat().st_mode
    if not stat.S_ISDIR(mode) or mode & 0o077 or root.stat().st_uid != os.getuid():
        raise ValueError("existing owner-only workspace required")
    db = root / "jobs.sqlite"
    info = db.lstat()
    if not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid():
        raise ValueError("existing owner-local database required")
    connection = sqlite3.connect(db.absolute().as_uri() + "?mode=ro",
                                      uri=True, timeout=5, isolation_level=None)
    try:
        connection.row_factory = sqlite3.Row
        connection.execute("PRAGMA query_only = ON")
        connection.execute("BEGIN")
        yield _ReadOnlyLab(root, connection)
    finally:
        connection.close()


def _step(task, status, evidence, *, related=None):
    if not _is_digest(evidence) or (related is not None and not _is_digest(related)):
        raise ValueError("invalid referenced evidence identity")
    result = {"task": task, "disposition": status, "receipt_sha256": evidence}
    if related is not None:
        result["related_receipt_sha256"] = related
    return result


def _timeline(report, identifier):
    stages = report.get("stages")
    if (report.get("schema") != "tradelab.quant.local-role-run.v1"
            or report.get("scope") != "local_binance_spot_development_only"
            or report.get("experiment_sha256") != identifier
            or report.get("qualification") is not False
            or report.get("paper_eligible") is not False
            or type(stages) is not list or len(stages) > len(_SCOPED_PHASES)):
        raise ValueError("unrecognized linked research timeline")
    for index, row in enumerate(stages):
        role, task, states = _SCOPED_PHASES[index]
        if (type(row) is not dict or set(row) != {"role", "task", "status", "evidence_sha256"}
                or row["role"] != role or row["task"] != task or row["status"] not in states
                or not _is_digest(row["evidence_sha256"])):
            raise ValueError("unrecognized linked research stage")
        if row["status"].endswith("REJECTED") and index != len(stages) - 1:
            raise ValueError("research stages after a terminal rejection")
    state = ("rejected" if stages and stages[-1]["status"].endswith("REJECTED")
             else "complete" if len(stages) == len(_SCOPED_PHASES)
             else "in_progress" if stages else "not_started")
    if report.get("state") != state:
        raise ValueError("inconsistent linked research state")
    return state, stages


def _project(lab, identifier, task):
    from experiment_identity import read_record

    intent = read_record(lab, identifier)
    if intent is None:
        raise ValueError("unknown experiment")
    selected = _TASK_ROLES[task]
    evidence = {key: [] for key in selected}
    blocked = False
    if task == "development_timeline":
        state, stages = _timeline(read(lab, identifier), identifier)
        blocked = state == "rejected"
        for row in stages:
            # The Market Scout legacy observation remains valid without an
            # optional richer profile. If a profile is linked, validate it
            # before exposing its digest as supplementary evidence.
            profile = read_profile(lab, identifier) if row["role"] == "market_scout" else None
            evidence[_TIMELINE_ROLES[row["role"]]].append(_step(
                row["task"], row["status"], row["evidence_sha256"],
                related=profile["sha256"] if profile is not None else None,
            ))
    elif task == "backtest_receipt":
        receipt = read_report(lab, identifier)
        if receipt is not None:
            body = json.loads(receipt["body"])
            status = body.get("status")
            if (status, body.get("executed")) not in (
                ("BACKTESTED", True), ("BACKTEST_REJECTED", False), ("COMPILE_REJECTED", False),
            ) or type(body.get("executed")) is not bool:
                raise ValueError("unrecognized linked backtest disposition")
            evidence["backtesting"].append(_step(
                "review_existing_pine_backtest", status, receipt["sha256"],
            ))
    elif task == "terminal_risk_followup":
        state, stages = _timeline(read(lab, identifier), identifier)
        if state in ("complete", "rejected") and len(stages) >= 3:
            linked = followup(lab, identifier, persist=False)
            if linked is not None:
                if (linked.get("schema") != "tradelab.quant.role-risk-followup.v1"
                        or linked.get("experiment_sha256") != identifier
                        or linked.get("timeline_terminal_sha256") != stages[-1]["evidence_sha256"]
                        or linked.get("decision") != "blocked_no_authority"
                        or linked.get("role") != "risk_officer"
                        or linked.get("qualification") is not False
                        or linked.get("paper_eligible") is not False):
                    raise ValueError("unrecognized linked risk follow-up")
                risk = linked["risk_evidence"]
                report = json.loads(risk["body"])
                if (report.get("experiment_sha256") != identifier
                        or report.get("risk_approval") is not False
                        or report.get("paper_eligible") is not False):
                    raise ValueError("unrecognized linked risk receipt")
                evidence["risk_management"].append(_step(
                    linked["task"], linked["decision"], risk["sha256"],
                    related=linked["timeline_terminal_sha256"],
                ))

    def disposition(key, steps):
        if key not in _TASK_ROLE_SET:
            return "catalog_only"
        if key not in selected:
            return "unrelated"
        if not steps:
            return "blocked_by_prior_rejection" if blocked else "not_run"
        return ("rejected" if steps[-1]["disposition"].endswith("REJECTED")
                else "recorded_deterministic")

    return {
        "schema": "tradelab.quant.desk-role-evidence.v1",
        "scope": "owner_local_development_only",
        "experiment_sha256": identifier,
        "intent_pins": {key: intent[key] for key in (
            "strategy_revision_sha256", "development_plan_sha256", "development_data_sha256",
        )},
        "task": task,
        "selection_kind": "evidence_query_not_dispatch",
        "selected_roles": list(selected),
        "roles": [
            {"id": key, "label": name, "selected": key in selected,
             "state": disposition(key, evidence.get(key, [])),
             "tasks": evidence.get(key, [])}
            for key, name in _ROLES
        ],
        "new_execution": False,
        "model_provider_used": False,
        "qualification": False,
        "risk_approval": False,
        "paper_eligible": False,
        "live_order_authority": False,
    }


def read_desk_evidence(root, identifier, *, task):
    """Read one allowlisted projection; reject bad tasks before opening anything."""
    if type(task) is not str or task not in _TASK_ROLES:
        raise ValueError("unsupported desk evidence task")
    if not _is_digest(identifier):
        raise ValueError("invalid experiment")
    with _open_existing(root) as lab:
        return _project(lab, identifier, task)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path)
    parser.add_argument("--task", choices=_TASK_ROLES)
    parser.add_argument("--operational-capabilities", action="store_true")
    parser.add_argument("experiment_sha256", nargs="?")
    args = parser.parse_args()
    fields = (args.root, args.task, args.experiment_sha256)
    if args.operational_capabilities:
        if any(field is not None for field in fields):
            parser.error("capability metadata cannot be combined with a research evidence request")
        print(canonical(operational_capabilities()))
        return
    if any(field is None for field in fields):
        parser.error("evidence requires --root, --task and experiment SHA-256")
    try:
        result = read_desk_evidence(args.root, args.experiment_sha256, task=args.task)
    except (ValueError, OSError, sqlite3.Error):
        # Never print local paths, strategy text, or submitted identifiers.
        parser.error("linked local development evidence unavailable")
    print(canonical(result))


if __name__ == "__main__":
    main()
