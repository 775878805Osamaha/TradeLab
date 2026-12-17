"""Owner-local forward development diagnostic, not a sealed qualification."""
from decimal import Decimal
from hashlib import sha256
import json
from pathlib import Path
from time import monotonic

from experiment_identity import load_verified_record, read_record
from history_engine.backtest import (
    BacktestCancelled, BacktestError, BacktestScope, MAX_PARTITION_ROWS,
    bounded_history_pages, run_backtest,
)
from history_engine.preview import MAX_WALL_SECONDS
from intent_backtest import _FIELDS, _engine_hash, _ms, _rows, read_report
from market_data import FRAMES
from pine_frontend import PineError
from pipeline import canonical
from research_walkforward_stage14 import EMBARGO
from runtime_probe.contract import MAX_ROWS

_SCHEMA = "tradelab.quant.intent-forward-diagnostic.v1"
_SCOPE = "local_binance_spot_development_only"


def _prior(lab, identifier):
    prior = read_report(lab, identifier)
    if prior is None:
        raise ValueError("a completed development backtest is required")
    data = json.loads(prior["body"])
    if data.get("status") != "BACKTESTED" or data.get("executed") is not True:
        raise ValueError("a completed development backtest is required")
    return prior, data


def read_validation(lab, identifier):
    if read_record(lab, identifier) is None:
        raise ValueError("unknown local development intent")
    with lab.queue._transaction() as db:
        if db.execute("SELECT 1 FROM sqlite_master WHERE type='table' AND "
                      "name='intent_forward_v1'").fetchone() is None:
            return None
        row = db.execute("SELECT report_sha256 FROM intent_forward_v1 "
                         "WHERE experiment_sha256=?", (identifier,)).fetchone()
    if row is None:
        return None
    prior, _ = _prior(lab, identifier)
    body = lab.get(row[0], max_bytes=32768).decode("utf-8")
    doc = json.loads(body)
    if (type(doc) is not dict or doc.get("schema") != _SCHEMA
            or doc.get("scope") != _SCOPE or doc.get("experiment_sha256") != identifier
            or doc.get("backtest_receipt_sha256") != prior["sha256"]
            or any(doc.get(key) is not False for key in
                   ("independent_holdout", "qualification", "paper_eligible"))):
        raise ValueError("forward diagnostic receipt linkage mismatch")
    return {"body": body, "sha256": row[0]}


def validate(lab, identifier):
    intent, data = load_verified_record(lab, identifier)
    meta = data.receipt
    count = len(data.bars)
    if (meta["provider"] != "binance" or meta.get("scope", {}).get("market") != "spot"
            or meta["price_basis"] != "last_trade" or not 400 <= count <= MAX_ROWS):
        raise ValueError("only bounded Binance Spot development data can be run")
    # Deterministically fix the split from input geometry before opening results.
    split = count // 2
    start = split + EMBARGO
    candidate = data.bars[start:]
    period = FRAMES[meta["timeframe"]] * 1000
    begin, end = _ms(candidate[0].time), _ms(candidate[-1].close_time)
    prior, past = _prior(lab, identifier)
    runtime = _engine_hash()
    if past.get("engine_sha256") != runtime:
        raise ValueError("replay requires the same audited backtest engine")
    fingerprint = sha256(runtime.encode("ascii") + Path(__file__).read_bytes()).hexdigest()
    existing = read_validation(lab, identifier)
    if existing is not None:
        if json.loads(existing["body"]).get("engine_sha256") != fingerprint:
            raise ValueError("forward diagnostic uses a different engine")
        return existing

    registry = lab.strategy_registry()
    revision = intent["strategy_revision_sha256"]
    entry = registry.get(revision)
    past_result = past.get("backtest")
    if (type(past_result) is not dict or past_result.get("bars") != count
            or past_result.get("source_sha256") != entry["source_sha256"]):
        raise ValueError("backtest receipt does not match its audited source")

    spec = BacktestScope("binance", meta["symbol"], period, begin, end, end,
                         MAX_ROWS, meta["tick_size"])
    deadline = monotonic() + MAX_WALL_SECONDS
    try:
        # Start a fresh Pine context. No pre-slice rows or position state enter it.
        result = run_backtest(registry.source(revision), spec,
                              bounded_history_pages(_rows(candidate), MAX_PARTITION_ROWS),
                              inputs=entry["settings"]["parameters"],
                              cancelled=lambda: monotonic() >= deadline, compact_ledger=True)
    except BacktestCancelled:
        raise ValueError("development diagnostic exceeded its existing worker deadline") from None
    except (BacktestError, PineError):
        result = None
    if result is not None and (result.source_sha256 != entry["source_sha256"]
                               or result.bars != len(candidate)):
        raise ValueError("forward diagnostic does not match audited inputs")
    report = {
        "schema": _SCHEMA, "scope": _SCOPE, "experiment_sha256": identifier,
        "strategy_revision_sha256": revision,
        "development_data_sha256": intent["development_data_sha256"],
        "backtest_receipt_sha256": prior["sha256"], "engine_sha256": fingerprint,
        "selection_warning": "full_development_already_available_not_out_of_sample",
        "independent_holdout": False, "qualification": False, "paper_eligible": False,
        "prior_context_range": [0, split], "embargo_range": [split, start],
        "evaluation_range": [start, count], "evaluation_open_ms": begin,
        "evaluation_end_ms": end,
        "status": "DEVELOPMENT_DIAGNOSTIC" if result is not None else "DIAGNOSTIC_REJECTED",
        "result": None if result is None else {
            key: format(value, "f") if isinstance(value, Decimal) else value
            for key in _FIELDS if (value := getattr(result, key)) is not None
        },
    }
    body = canonical(report)
    with lab.queue._transaction() as db:
        db.execute("CREATE TABLE IF NOT EXISTS intent_forward_v1 "
                   "(experiment_sha256 TEXT PRIMARY KEY NOT NULL, report_sha256 TEXT NOT NULL)")
        row = db.execute("SELECT report_sha256 FROM intent_forward_v1 "
                         "WHERE experiment_sha256=?", (identifier,)).fetchone()
        if row is None:
            digest = lab.put(body.encode())
            db.execute("INSERT INTO intent_forward_v1 VALUES (?,?)", (identifier, digest))
        else:
            digest = row[0]
            if lab.get(digest, max_bytes=32768) != body.encode():
                raise ValueError("forward diagnostic changed for the same intent")
    return {"body": body, "sha256": digest}
