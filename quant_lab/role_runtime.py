"""Explicit owner-local research orchestration; no scheduler or trading grants."""
import json
from hashlib import sha256

import intent_backtest
import intent_validation
from role_market_scout import profile
from research_worker_lease import own_research_worker as _own_research_worker
from experiment_identity import load_verified_record, read_record
from pipeline import canonical
from runtime_probe.contract import MAX_ROWS

_SCOPE = "local_binance_spot_development_only"
_STEPS = (
    ("chief_of_staff", "verify_intent", ("accepted",)),
    ("market_scout", "inspect_confirmed_market", ("observed",)),
    ("strategy_researcher", "compile_and_backtest", ("BACKTESTED", "BACKTEST_REJECTED", "COMPILE_REJECTED")),
    ("strategy_researcher", "forward_development_diagnostic", ("DEVELOPMENT_DIAGNOSTIC", "DIAGNOSTIC_REJECTED")),
)
_PENDING = ("independent_validator", "portfolio_manager", "risk_officer", "execution_trader")


def _stored(lab, identifier):
    with lab.queue._transaction() as db:
        if not db.execute("SELECT 1 FROM sqlite_master WHERE type='table' AND "
                          "name='local_role_steps_v1'").fetchone():
            return []
        return db.execute("SELECT phase, status, digest, previous FROM local_role_steps_v1 "
                          "WHERE intent=? ORDER BY phase LIMIT 5", (identifier,)).fetchall()


def _snapshot(lab, identifier):
    admitted = read_record(lab, identifier)
    if admitted is None:
        raise ValueError("unknown local intent")
    result, previous, blocked = [], identifier, False
    for i, row in enumerate(_stored(lab, identifier)):
        if i >= len(_STEPS) or row[0] != i or row[3] != previous or blocked:
            raise ValueError("invalid research progress chain")
        role, task, statuses = _STEPS[i]
        status, digest = row[1:3]
        if status not in statuses:
            raise ValueError("invalid research step status")
        receipt = json.loads(lab.get(digest, max_bytes=32768))
        if type(receipt) is not dict or any(receipt.get(k) != v for k, v in {
            "intent": identifier, "previous": previous, "phase": i, "status": status,
        }.items()):
            raise ValueError("research evidence does not match its checkpoint")
        if i == 0 and receipt.get("plan_sha256") != admitted["development_plan_sha256"]:
            raise ValueError("research plan evidence no longer matches")
        if i == 1 and (receipt.get("data_sha256") != admitted["development_data_sha256"]
                       or type(receipt.get("bars")) is not int or not 400 <= receipt["bars"] <= MAX_ROWS):
            raise ValueError("market evidence no longer matches")
        if i >= 2:
            current = (intent_backtest.read_report if i == 2 else
                       intent_validation.read_validation)(lab, identifier)
            if (current is None or receipt.get("adapter_sha256") != current["sha256"]
                    or json.loads(current["body"]).get("status") != status):
                raise ValueError("research engine receipt no longer matches")
        result.append({"role": role, "task": task, "status": status, "evidence_sha256": digest})
        previous = digest
        blocked = status.endswith("REJECTED")
    return result, previous, blocked


def read(lab, identifier):
    stages, _, blocked = _snapshot(lab, identifier)
    executed = {stage["role"] for stage in stages}
    roles = tuple(dict.fromkeys([*(step[0] for step in _STEPS), *_PENDING]))
    return {"schema": "tradelab.quant.local-role-run.v1", "scope": _SCOPE,
            "experiment_sha256": identifier, "stages": stages,
            "state": ("rejected" if blocked else "complete" if len(stages) == len(_STEPS)
                      else "in_progress" if stages else "not_started"),
            "roles_not_executed": [role for role in roles if role not in executed],
            "qualification": False, "paper_eligible": False}


def _record(lab, identifier, phase, previous, status, details):
    payload = {"intent": identifier, "phase": phase, "previous": previous,
               "status": status, **details}
    digest = lab.put(canonical(payload).encode())
    with lab.queue._transaction() as db:
        db.execute("CREATE TABLE IF NOT EXISTS local_role_steps_v1 ("
                   "intent TEXT NOT NULL, phase INTEGER NOT NULL, status TEXT NOT NULL,"
                   " digest TEXT NOT NULL, previous TEXT NOT NULL, PRIMARY KEY(intent,phase))")
        db.execute("INSERT OR IGNORE INTO local_role_steps_v1 VALUES(?,?,?,?,?)",
                   (identifier, phase, status, digest, previous))
        found = db.execute("SELECT status,digest,previous FROM local_role_steps_v1 "
                           "WHERE intent=? AND phase=?", (identifier, phase)).fetchone()
        if tuple(found) != (status, digest, previous):
            raise ValueError("research step changed while running")


def run(lab, identifier):
    with _own_research_worker(lab):
        return _run_owned(lab, identifier)


def _run_owned(lab, identifier):
    stages, previous, blocked = _snapshot(lab, identifier)
    if blocked or len(stages) == len(_STEPS):
        return read(lab, identifier)
    intent, data = load_verified_record(lab, identifier)
    meta = data.receipt
    if (meta["provider"] != "binance" or meta.get("scope", {}).get("market") != "spot"
            or meta["price_basis"] != "last_trade" or not 400 <= len(data.bars) <= MAX_ROWS):
        raise ValueError("research role runtime requires admitted Binance Spot development data")
    while len(stages) < len(_STEPS):
        i = len(stages)
        if i == 0:
            status, details = "accepted", {"plan_sha256": intent["development_plan_sha256"]}
        elif i == 1:
            bars = data.bars
            if any(a.close_time != b.time for a, b in zip(bars, bars[1:])):
                raise ValueError("market scout requires contiguous closed data")
            status, details = "observed", {"bars": len(bars), "open": bars[0].time.isoformat(),
                                          "close": bars[-1].close_time.isoformat(),
                                          "data_sha256": intent["development_data_sha256"],
                                          "market_profile_sha256": profile(lab, identifier, data)}
        else:
            adapter = intent_backtest.execute if i == 2 else intent_validation.validate
            receipt = adapter(lab, identifier)
            status = json.loads(receipt["body"])["status"]
            if status not in _STEPS[i][2]:
                raise ValueError("unexpected research adapter disposition")
            details = {"adapter_sha256": receipt["sha256"]}
        _record(lab, identifier, i, previous, status, details)
        stages, previous, blocked = _snapshot(lab, identifier)
        if blocked:
            break
    return read(lab, identifier)


def _hypothesis_context(lab, identifier):
    from role_market_scout import read_profile

    market = read_profile(lab, identifier)
    if market is None:
        raise ValueError("verified Market Scout profile required")
    return market["sha256"], json.loads(market["body"])["closed_bars"]


def _hypothesis_payload(identifier, profile_sha256, observations, suggestion):
    return {
        "schema": "tradelab.quant.offline-hypothesis.v1",
        "scope": _SCOPE,
        "experiment_sha256": identifier,
        "market_profile_sha256": profile_sha256,
        "observations": observations,
        "mode": "deterministic_offline_no_model",
        "status": "unvalidated_suggestion",
        "hypothesis": suggestion,
        "qualification": False,
        "paper_eligible": False,
    }


def read_hypothesis(lab, identifier):
    profile_sha256, observations = _hypothesis_context(lab, identifier)
    with lab.queue._transaction() as db:
        if not db.execute("SELECT 1 FROM sqlite_master WHERE type='table' AND "
                          "name='local_role_hypotheses_v1'").fetchone():
            return None
        row = db.execute("SELECT digest FROM local_role_hypotheses_v1 "
                         "WHERE intent=?", (identifier,)).fetchone()
    if row is None:
        return None
    body = lab.get(row[0], max_bytes=4096).decode()
    # V1 has a single known deterministic rule. Recheck exact canonical bytes
    # against pinned scout evidence; do not invoke a provider when reopening.
    expected = _hypothesis_payload(identifier, profile_sha256, observations, {
        "family": "trend", "feature": "close", "window": min(20, observations),
    })
    if body != canonical(expected):
        raise ValueError("hypothesis does not match its immutable context")
    return {"body": body, "sha256": row[0]}


def draft_hypothesis(lab, identifier, *, token_budget):
    from dataclasses import asdict
    from research_model_router import Provider, ResearchRequest, TokenBudget, offline_baseline, route_hypothesis

    budget = TokenBudget(token_budget)
    with _own_research_worker(lab):
        found = read_hypothesis(lab, identifier)
        if found is not None:
            return found
        profile_sha256, observations = _hypothesis_context(lab, identifier)
        result = route_hypothesis(
            ResearchRequest(observations, ("close",)),
            (Provider("offline-baseline", 64, 32, offline_baseline),),
            budget,
            timeout_seconds=1,
        )
        if result.hypothesis is None:
            raise ValueError("offline hypothesis unavailable within budget")
        payload = _hypothesis_payload(identifier, profile_sha256, observations, asdict(result.hypothesis))
        digest = lab.put(canonical(payload).encode())
        with lab.queue._transaction() as db:
            db.execute("CREATE TABLE IF NOT EXISTS local_role_hypotheses_v1 ("
                       "intent TEXT PRIMARY KEY, digest TEXT NOT NULL)")
            db.execute("INSERT INTO local_role_hypotheses_v1 VALUES (?, ?)", (identifier, digest))
        return read_hypothesis(lab, identifier)


def audit_boundaries(lab, identifier):
    """Reconcile completed reports without changing the v1 role timeline.

    This is the independent validator's *metadata* check. The development
    backtest already saw the full sample, including the forward interval.
    This cannot issue an out-of-sample, qualification or trading verdict.
    """
    from sqlite3 import Error as DatabaseError

    try:
        return _audit_boundaries(lab, identifier)
    except (ValueError, KeyError, TypeError, AttributeError, OSError, OverflowError,
            DatabaseError, RecursionError):
        raise ValueError("development boundary evidence unavailable or inconsistent") from None


def _audit_boundaries(lab, identifier):
    from datetime import datetime, timedelta

    from intent_backtest import _ms
    from intent_risk_review import review
    from market_data import FRAMES
    from research_walkforward_stage14 import EMBARGO
    from role_market_scout import read_profile

    def checked(body):
        doc = json.loads(body)
        if type(doc) is not dict or canonical(doc) != body:
            raise ValueError("invalid receipt")
        return doc

    def utc_ms(stamp):
        instant = datetime.fromisoformat(stamp)
        if (instant.utcoffset() != timedelta(0) or instant.isoformat() != stamp
                or instant.microsecond % 1000):
            raise ValueError("invalid UTC timestamp")
        return _ms(instant)

    timeline = read(lab, identifier)
    if timeline["state"] != "complete":
        raise ValueError("complete development evidence required")
    stages = timeline["stages"]
    # Resolve immutable checkpoint digests first, then check live pointers.
    evidence = [checked(lab.get(s["evidence_sha256"], max_bytes=32768).decode())
                for s in stages]
    witness = evidence[1]
    scout = read_profile(lab, identifier)
    prior = intent_backtest.read_report(lab, identifier)
    diagnostic = intent_validation.read_validation(lab, identifier)
    if (not scout or scout["sha256"] != witness["market_profile_sha256"]
            or not prior or prior["sha256"] != evidence[2]["adapter_sha256"]
            or not diagnostic or diagnostic["sha256"] != evidence[3]["adapter_sha256"]):
        raise ValueError("changed research evidence")
    market, full, forward = (checked(r["body"]) for r in (scout, prior, diagnostic))
    bars = witness["bars"]
    period = FRAMES[market["timeframe"]] * 1000
    first, end = utc_ms(witness["open"]), utc_ms(witness["close"])
    split = bars // 2
    start = split + EMBARGO
    begin = first + start * period
    expected = {
        "prior_context_range": [0, split], "embargo_range": [split, start],
        "evaluation_range": [start, bars], "evaluation_open_ms": begin,
        "evaluation_end_ms": end,
        "strategy_revision_sha256": full["strategy_revision_sha256"],
        "development_data_sha256": witness["data_sha256"],
        "backtest_receipt_sha256": prior["sha256"],
        "selection_warning": "full_development_already_available_not_out_of_sample",
        "status": "DEVELOPMENT_DIAGNOSTIC",
    }
    # Canonical comparisons reject booleans masquerading as integer offsets.
    if (end - first != bars * period or begin >= end
            or utc_ms(market["open"]) != end - market["closed_bars"] * period
            or full["status"] != "BACKTESTED" or full["executed"] is not True
            or canonical({k: forward[k] for k in expected}) != canonical(expected)):
        raise ValueError("interval mismatch")
    source = lab.strategy_registry().get(full["strategy_revision_sha256"])["source_sha256"]
    for result, count in ((full["backtest"], bars), (forward["result"], bars-start)):
        if (type(result["bars"]) is not int or result["bars"] != count
                or result["source_sha256"] != source
                or result["input_sha256"] != full["backtest"]["input_sha256"]):
            raise ValueError("result lineage mismatch")

    # Only surface an already-recorded veto. Absence never implies approval.
    risk = review(lab, identifier, persist=False)
    if risk is not None:
        veto = checked(risk["body"])
        if (veto["backtest_receipt_sha256"] != prior["sha256"]
                or veto["risk_approval"] is not False or veto["paper_eligible"] is not False):
            raise ValueError("risk linkage mismatch")
    if read(lab, identifier) != timeline:
        raise ValueError("changed research timeline")
    return {
        "schema": "tradelab.quant.development-boundary-audit.v1", "scope": _SCOPE,
        "experiment_sha256": identifier, "role": "independent_validator",
        "task": "reconcile_saved_development_intervals",
        "timeline_terminal_sha256": stages[-1]["evidence_sha256"],
        "diagnostic_sha256": diagnostic["sha256"],
        "bars": bars, "context_bars": split, "embargo_bars": EMBARGO,
        "evaluation_bars": bars-start, "evaluation_open_ms": begin, "evaluation_end_ms": end,
        "intervals_consistent": True, "selection_warning": expected["selection_warning"],
        "independent_holdout": False, "qualification": False, "paper_eligible": False,
        "risk_approval": False, "execution_allowed": False,
        "risk_state": "recorded_veto" if risk is not None else "review_absent_blocked",
        "risk_evidence_sha256": risk["sha256"] if risk is not None else None,
    }
