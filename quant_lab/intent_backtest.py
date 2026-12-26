"""Explicit owner-local development evidence, never a qualification or trading gate."""
from decimal import Decimal
from hashlib import sha256
import json
from pathlib import Path
import re
from time import monotonic

from ahv10_state_receipt import runtime_fingerprint
from experiment_identity import load_verified_record, read_record
from history_engine.backtest import (
    BacktestCancelled, BacktestError, BacktestScope, MAX_PARTITION_ROWS,
    bounded_history_pages, run_backtest,
)
from history_engine.preview import MAX_WALL_SECONDS
from market_data import EPOCH, FRAMES
from pine_frontend import PineError
from pipeline import canonical
from runtime_probe.contract import MAX_ROWS

_SCHEMA = "tradelab.quant.intent-backtest.v1"
_SCOPE = "local_binance_spot_development_only"
_PINS = ("experiment_sha256", "strategy_revision_sha256",
         "development_plan_sha256", "development_data_sha256")
_FIELDS = ("bars", "fills", "closed_trades", "source_sha256", "input_sha256",
           "market_sha256", "strategy_sha256", "final_equity", "final_net_profit",
           "final_open_profit", "max_drawdown")
_HASH = re.compile(r"[0-9a-f]{64}\Z")


def _engine_hash():
    base = Path(__file__).resolve().parent
    h = sha256(runtime_fingerprint().encode("ascii"))
    for name in ("intent_backtest.py", "market_data.py", "history_engine/backtest.py"):
        h.update(sha256((base / name).read_bytes()).digest())
    return h.hexdigest()


def _ms(time):
    d = time - EPOCH
    if d.microseconds % 1000:
        raise BacktestError("non-millisecond history is not supported")
    return (d.days * 86400 + d.seconds) * 1000 + d.microseconds // 1000


def _rows(bars):
    # Bind both the original provider audit and the decoded float feed tape.
    for b in bars:
        yield (_ms(b.time), _ms(b.close_time), *(
            format(Decimal(str(x)), "f")
            for x in (b.open, b.high, b.low, b.close, b.volume)
        ))


def read_report(lab, identifier):
    """Read a past result without recompiling or opening source/market data."""
    intent = read_record(lab, identifier)
    if intent is None:
        raise ValueError("unknown local development intent")
    with lab.queue._transaction() as db:
        if not db.execute(
            "SELECT 1 FROM sqlite_master WHERE type='table' AND name='intent_backtests_v1'"
        ).fetchone():
            return None
        pointer = db.execute(
            "SELECT report_sha256 FROM intent_backtests_v1 WHERE experiment_sha256=?",
            (identifier,),
        ).fetchone()
    if pointer is None:
        return None
    body = lab.get(pointer[0], max_bytes=32768).decode("utf-8")
    info = json.loads(body)
    if (type(info) is not dict or info.get("schema") != _SCHEMA or info.get("scope") != _SCOPE
            or any(info.get(key) != intent[key] for key in _PINS)
            or info.get("paper_eligible") is not False or info.get("validation_performed") is not False):
        raise ValueError("stored development report does not match its intent")
    return {"body": body, "sha256": pointer[0]}


def execute(lab, identifier, *, cancelled=None):
    """Explicit, idempotent first development backtest for one immutable intent."""
    intent, data = load_verified_record(lab, identifier)
    meta = data.receipt
    if (meta["provider"] != "binance" or meta.get("scope", {}).get("market") != "spot"
            or meta["price_basis"] != "last_trade" or not 1 <= len(data.bars) <= MAX_ROWS):
        raise ValueError("only bounded Binance Spot development data can be run")
    engine = _engine_hash()
    existing = read_report(lab, identifier)
    if existing is not None:
        if json.loads(existing["body"]).get("engine_sha256") != engine:
            raise ValueError("existing evidence uses a different engine; freeze a new revision")
        return existing
    registry = lab.strategy_registry()
    revision = intent["strategy_revision_sha256"]
    entry = registry.get(revision)
    compile_proof = registry.compile_draft(revision)
    proof = {key: compile_proof[key] for key in ("outcome", "script_kind")}
    proof["diagnostics"] = [{k: row[k] for k in ("code", "line", "column")}
                            for row in compile_proof["diagnostics"]]
    report = {**{key: intent[key] for key in _PINS},
              "schema": _SCHEMA, "scope": _SCOPE, "engine_sha256": engine,
              "status": "COMPILE_REJECTED", "executed": False, "paper_eligible": False,
              "validation_performed": False, "compile": proof, "backtest": None}
    if proof["outcome"] == "accepted" and proof["script_kind"] != "strategy":
        report["status"] = "BACKTEST_REJECTED"
    if proof["outcome"] == "accepted" and proof["script_kind"] == "strategy":
        report["status"] = "BACKTEST_REJECTED"
        try:
            end = _ms(data.bars[-1].close_time)
            spec = BacktestScope("binance", meta["symbol"], FRAMES[meta["timeframe"]] * 1000,
                                 _ms(data.bars[0].time), end, end, MAX_ROWS, meta["tick_size"])
            deadline = monotonic() + MAX_WALL_SECONDS
            result = run_backtest(registry.source(revision), spec,
                        bounded_history_pages(_rows(data.bars), MAX_PARTITION_ROWS),
                        inputs=entry["settings"]["parameters"],
                        cancelled=lambda: (cancelled is not None and cancelled()) or monotonic() >= deadline,
                        compact_ledger=True)
        except BacktestCancelled:
            if cancelled is not None and cancelled():
                raise
            # Transient capacity failure must not pin a nondeterministic result.
            raise ValueError("development backtest exceeded its existing worker deadline") from None
        except (BacktestError, PineError):
            pass
        else:
            if (result.source_sha256 != entry["source_sha256"] or result.bars != len(data.bars)
                    or any(not _HASH.fullmatch(getattr(result, k)) for k in _FIELDS if k.endswith("_sha256"))):
                raise ValueError("development execution does not match its audited inputs")
            report.update(status="BACKTESTED", executed=True, backtest={
                key: format(value, "f") if isinstance(value, Decimal) else value
                for key in _FIELDS if (value := getattr(result, key)) is not None
            })
    body = canonical(report)
    payload = body.encode("utf-8")
    if len(payload) > 32768:
        raise ValueError("unexpected development receipt size")
    with lab.queue._transaction() as db:
        db.execute("""CREATE TABLE IF NOT EXISTS intent_backtests_v1 (
            experiment_sha256 TEXT PRIMARY KEY NOT NULL, report_sha256 TEXT NOT NULL
        )""")
        pointer = db.execute(
            "SELECT report_sha256 FROM intent_backtests_v1 WHERE experiment_sha256=?",
            (identifier,),
        ).fetchone()
        if pointer is None:
            report_hash = lab.put(payload)
            db.execute("INSERT INTO intent_backtests_v1 VALUES (?,?)", (identifier, report_hash))
        else:
            report_hash = pointer[0]
            if lab.get(report_hash, max_bytes=32768) != payload:
                raise ValueError("development evidence changed for the same intent")
    return {"body": body, "sha256": report_hash}
