"""Owner-local research Trade Ticket: no execution or model authority."""

import argparse
from hashlib import sha256
import json
from pathlib import Path
import sqlite3
from time import time

from intent_backtest import read_report
from intent_risk_review import review
from local_worker import LocalLab
from pipeline import canonical
from quant_desk_evidence import _ReadOnlyLab, _is_digest, _open_existing
from strategy_registry import MAX_REVISIONS

_SCHEMA = "tradelab.quant.research-trade-ticket.v1"
_TABLE = "research_trade_tickets_v1"
_TTL_SECONDS = 900
_MAX_BYTES = 8192


def _pin(value):
    if not _is_digest(value):
        raise ValueError("exact evidence pins required")
    return value


def _seconds(value):
    if type(value) is not int or not 0 <= value <= (1 << 53) - 1 - _TTL_SECONDS:
        raise ValueError("invalid whole-second UTC clock")
    return value


def _evidence(lab, experiment, backtest_pin, risk_pin):
    backtest = read_report(lab, experiment)
    if backtest is None or backtest["sha256"] != backtest_pin:
        raise ValueError("pinned completed backtest required")
    proof = json.loads(backtest["body"])
    result = proof.get("backtest")
    if (proof.get("status") != "BACKTESTED" or proof.get("executed") is not True
            or type(result) is not dict
            or proof.get("compile", {}).get("outcome") != "accepted"
            or proof.get("compile", {}).get("script_kind") != "strategy"):
        raise ValueError("pinned completed strategy backtest required")
    risk = review(lab, experiment)
    if risk is None or risk["sha256"] != risk_pin:
        raise ValueError("pinned existing Risk Officer review required")
    assessment = json.loads(risk["body"])
    revision = _pin(proof["strategy_revision_sha256"])
    registry = lab.strategy_registry()
    strategy = registry.get(revision)
    if strategy is None or strategy["state"] != "DRAFT":
        raise ValueError("pinned draft revision required")
    lineage = registry.lineage(strategy["strategy_id"])
    if (not any(row["revision_sha256"] == revision for row in lineage)
            or strategy["source_sha256"] != _pin(result.get("source_sha256"))):
        raise ValueError("pinned strategy does not match development execution")
    return {
        "experiment_sha256": experiment,
        "strategy_revision_sha256": revision,
        "strategy_state": "DRAFT",
        "backtest_receipt_sha256": backtest_pin,
        "risk_review_sha256": risk_pin,
        "historical_market_sha256": _pin(result.get("market_sha256")),
        "development_data_sha256": _pin(proof.get("development_data_sha256")),
        "engine_sha256": _pin(proof.get("engine_sha256")),
        "confirmed_closed_trades": assessment["closed_trades"],
        "risk_review_reasons": assessment["reason_codes"],
    }


def _body(evidence, issued):
    return canonical({
        "schema": _SCHEMA,
        "scope": "local_development_research_only",
        **evidence,
        "issued_at_utc_seconds": issued,
        "expires_at_utc_seconds": issued + _TTL_SECONDS,
        "market_snapshot": None,
        "proposal": None,
        "unknown_fields": ["market_snapshot", "direction", "entry", "stop",
                           "target", "quantity", "execution_costs"],
        "decision": "blocked_no_authority",
        "qualification": False,
        "risk_approval": False,
        "paper_eligible": False,
        "execution_allowed": False,
        "live_order_authority": False,
    })


def _exists(db):
    return db.execute("SELECT 1 FROM sqlite_master WHERE type='table' AND name=?",
                      (_TABLE,)).fetchone() is not None


def _lookup(db, experiment):
    return db.execute(
        "SELECT ticket_sha256, issued, backtest_sha256, risk_sha256 "
        "FROM research_trade_tickets_v1 WHERE experiment=?", (experiment,),
    ).fetchone()


def _wire(body, pin, issued, at):
    if at < issued:
        raise ValueError("ticket is later than the current UTC clock")
    return {"body": body, "sha256": pin,
            "freshness": "expired" if at >= issued + _TTL_SECONDS else "within_research_window"}


def _reopen(lab, experiment, row, expected, at):
    pin, issued, backtest, risk = row
    if _pin(pin) != expected:
        raise ValueError("ticket does not match the independently retained pin")
    issued = _seconds(issued)
    body = _body(_evidence(lab, experiment, _pin(backtest), _pin(risk)), issued)
    if lab.get(pin, max_bytes=_MAX_BYTES) != body.encode("utf-8"):
        raise ValueError("stored ticket does not match its linked evidence")
    return _wire(body, pin, issued, at)


def record(lab, experiment, *, backtest_sha256, risk_sha256, now=None):
    """Explicitly record one immutable research ticket per experiment."""
    experiment, backtest, risk = map(_pin, (experiment, backtest_sha256, risk_sha256))
    at = _seconds(int(time()) if now is None else now)
    # Recheck all links inside the same existing SQLite transaction.
    with lab.queue._transaction() as db:
        view = _ReadOnlyLab(lab.root, db)
        evidence = _evidence(view, experiment, backtest, risk)
        db.execute("""CREATE TABLE IF NOT EXISTS research_trade_tickets_v1 (
            experiment TEXT PRIMARY KEY NOT NULL, ticket_sha256 TEXT NOT NULL UNIQUE,
            issued INTEGER NOT NULL, backtest_sha256 TEXT NOT NULL, risk_sha256 TEXT NOT NULL)""")
        prior = _lookup(db, experiment)
        if prior is not None:
            if (prior["backtest_sha256"], prior["risk_sha256"]) != (backtest, risk):
                raise ValueError("cannot replace the linked evidence of a recorded ticket")
            return _reopen(view, experiment, prior, prior["ticket_sha256"], at)
        if db.execute("SELECT COUNT(*) FROM research_trade_tickets_v1").fetchone()[0] >= MAX_REVISIONS:
            raise ValueError("local research ticket quota reached")
        body = _body(evidence, at)
        raw = body.encode("utf-8")
        if len(raw) > _MAX_BYTES:
            raise ValueError("research ticket exceeds its audit size budget")
        pin = sha256(raw).hexdigest()
        if lab.put(raw) != pin:
            raise ValueError("research ticket artifact pin mismatch")
        db.execute("INSERT INTO research_trade_tickets_v1 VALUES (?, ?, ?, ?, ?)",
                   (experiment, pin, at, backtest, risk))
        return _wire(body, pin, at, at)


def read(root, experiment, *, expected_sha256, now=None):
    """Reopen in one read-only snapshot; never recalculate or place orders."""
    experiment, expected = map(_pin, (experiment, expected_sha256))
    at = _seconds(int(time()) if now is None else now)
    with _open_existing(root) as view, view._transaction() as db:
        row = _lookup(db, experiment) if _exists(db) else None
        if row is None:
            raise ValueError("recorded research ticket unavailable")
        return _reopen(view, experiment, row, expected, at)


class _ArgumentParser(argparse.ArgumentParser):
    def error(self, message):
        self.exit(2, "Linked local research ticket arguments or evidence rejected.\n")


def main():
    parser = _ArgumentParser(description=__doc__, allow_abbrev=False)
    parser.add_argument("--root", required=True, type=Path)
    commands = parser.add_subparsers(dest="action", required=True)
    issue = commands.add_parser("record", allow_abbrev=False)
    issue.add_argument("experiment")
    issue.add_argument("--backtest-sha256", required=True)
    issue.add_argument("--risk-sha256", required=True)
    reopen = commands.add_parser("read", allow_abbrev=False)
    reopen.add_argument("experiment")
    reopen.add_argument("--expected-sha256", required=True)
    args = parser.parse_args()
    try:
        if args.action == "record":
            # This CLI must never bootstrap an unqualified workspace.
            with _open_existing(args.root):
                pass
            result = record(LocalLab(args.root), args.experiment,
                            backtest_sha256=args.backtest_sha256, risk_sha256=args.risk_sha256)
        else:
            result = read(args.root, args.experiment, expected_sha256=args.expected_sha256)
    except (ValueError, OSError, KeyError, TypeError, AttributeError, sqlite3.Error):
        parser.error("linked local research ticket unavailable")
    print(canonical(result))


if __name__ == "__main__":
    main()
