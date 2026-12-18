"""Explicit owner-local research orchestration; no scheduler or trading grants."""
import json
import os
import stat
from contextlib import contextmanager
from hashlib import sha256

import intent_backtest
import intent_validation
from role_market_scout import profile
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


class ResearchWorkerBusy(ValueError):
    """An explicit research run already owns the local worker."""


@contextmanager
def _own_research_worker(lab):
    """Only one explicit research run may spend this owner-local budget.

    An OS-held lock needs no persisted running flag or stale lease takeover:
    process exit closes the descriptor. Durable results remain in SQLite.
    """
    import fcntl

    fd = os.open(lab.root, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW | os.O_CLOEXEC)
    try:
        meta = os.fstat(fd)
        if meta.st_uid != os.getuid() or meta.st_mode & (stat.S_IRWXG | stat.S_IRWXO):
            raise ValueError("research worker directory is not owner-only")
        try:
            fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError as exc:
            raise ResearchWorkerBusy("local research worker busy") from exc
        yield
    finally:
        os.close(fd)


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
