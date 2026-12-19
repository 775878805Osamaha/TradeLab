"""Owner-only prospective public diagnostic. Local clock and source are not authenticated."""
import argparse
from datetime import datetime, timezone
from hashlib import sha256
import json
from pathlib import Path
from time import monotonic

from experiment_identity import load_verified_record
from history_engine.backtest import BacktestScope, MAX_PARTITION_ROWS, bounded_history_pages, run_backtest
from history_engine.preview import MAX_WALL_SECONDS
from intent_backtest import _engine_hash, _ms, _rows
from intent_validation import _prior
from local_worker import LocalLab
from market_data import FRAMES, load_dataset
from pipeline import canonical
from research_walkforward_stage14 import EMBARGO
from runtime_probe.contract import MAX_ROWS


def _now():
    return _ms(datetime.now(timezone.utc).replace(microsecond=0))


def _put(lab, value):
    body = canonical(value)
    return {"body": body, "sha256": lab.put(body.encode())}


def _read(lab, digest):
    return {"body": lab.get(digest, max_bytes=32768).decode(), "sha256": digest}


def _engine():
    return sha256(_engine_hash().encode() + Path(__file__).read_bytes()).hexdigest()


def _table(db):
    db.execute("""CREATE TABLE IF NOT EXISTS prospective_public_v1(
        intent TEXT PRIMARY KEY NOT NULL, plan TEXT NOT NULL,
        dataset TEXT, manifest TEXT, result TEXT)""")


def freeze(lab, identifier, start, end):
    intent, dataset = load_verified_record(lab, identifier)
    prior, proof = _prior(lab, identifier)
    meta = dataset.receipt
    if (meta["provider"] != "binance" or meta["scope"].get("market") != "spot"
            or proof["engine_sha256"] != _engine_hash()):
        raise ValueError("unsupported development scope or engine")
    period = FRAMES[meta["timeframe"]] * 1000
    close = _ms(dataset.bars[-1].close_time)
    now = _now()
    if (type(start) is not int or type(end) is not int or start % period or end % period
            or start <= now or start < close + EMBARGO * period
            or not 1 <= (end - start) // period <= MAX_ROWS):
        raise ValueError("requires a future aligned interval after the development embargo")
    value = {"schema": "tradelab.prospective-public-plan.v1", "intent": identifier,
             "source": proof["backtest"]["source_sha256"], "engine": _engine(),
             "revision": intent["strategy_revision_sha256"], "prior": prior["sha256"],
             "development": meta["sha256"], "development_close": close,
             "frozen_local_utc_ms": now, "clock_authenticated": False, "embargo_bars": EMBARGO,
             "start": start, "end": end, "period": period, "symbol": meta["symbol"],
             "timeframe": meta["timeframe"], "tick_size": meta["tick_size"]}
    with lab.queue._transaction() as db:
        _table(db)
        existing = db.execute("SELECT plan FROM prospective_public_v1 WHERE intent=?",
                              (identifier,)).fetchone()
        if existing is not None:
            old = _read(lab, existing["plan"])
            previous = json.loads(old["body"])
            if any(previous[k] != value[k] for k in value if k != "frozen_local_utc_ms"):
                raise ValueError("intent already has a different immutable plan")
            return old
        result = _put(lab, value)
        db.execute("INSERT INTO prospective_public_v1(intent,plan) VALUES (?,?)",
                   (identifier, result["sha256"]))
        return result


def _plan(lab, identifier):
    with lab.queue._transaction() as db:
        _table(db)
        row = db.execute("SELECT * FROM prospective_public_v1 WHERE intent=?",
                         (identifier,)).fetchone()
    if row is None:
        raise ValueError("unknown prospective plan")
    wire = _read(lab, row["plan"])
    body = json.loads(wire["body"])
    if body.get("schema") != "tradelab.prospective-public-plan.v1" or body.get("intent") != identifier:
        raise ValueError("stored plan linkage mismatch")
    return row, body


def _result(lab, row, plan):
    wire = _read(lab, row["result"])
    body = json.loads(wire["body"])
    expected = {
        "schema": "tradelab.prospective-public-diagnostic.v1",
        "plan": row["plan"], "intent": plan["intent"], "dataset": row["dataset"],
        "manifest": row["manifest"], "engine": plan["engine"],
        "start": plan["start"], "end": plan["end"],
        "bars": (plan["end"] - plan["start"]) // plan["period"],
    }
    if (type(body) is not dict or any(type(body.get(k)) is not type(v) or body[k] != v
                                     for k, v in expected.items())
            or any(body.get(k) is not False for k in (
                "qualification", "independent_holdout", "paper_eligible", "clock_authenticated"))):
        raise ValueError("prospective result does not match the frozen plan")
    return wire


def read(lab, identifier):
    row, plan = _plan(lab, identifier)
    return _result(lab, row, plan) if row["result"] is not None else _read(lab, row["plan"])


def evaluate(lab, identifier, csv, manifest):
    row, plan = _plan(lab, identifier)
    now = _now()
    if now < plan["end"] or _engine() != plan["engine"]:
        raise ValueError("evaluation requires an elapsed window and the frozen engine")
    data = load_dataset(csv, manifest)
    m = data.receipt
    begin, end, period = (plan[k] for k in ("start", "end", "period"))
    if (m["provider"] != "binance" or m["scope"].get("market") != "spot"
            or m["price_basis"] != "last_trade" or not m["source_uri"]
            or any(m[k] != plan[k] for k in ("symbol", "timeframe", "tick_size"))
            or m["sha256"] == plan["development"] or len(data.bars) != (end - begin) // period
            or _ms(data.bars[0].time) != begin or _ms(data.bars[-1].close_time) != end
            or any(a.close_time != b.time for a, b in zip(data.bars, data.bars[1:]))):
        raise ValueError("public artifact does not match the exact frozen window and series")
    intent, _ = load_verified_record(lab, identifier)
    prior, _ = _prior(lab, identifier)
    registry = lab.strategy_registry()
    revision = registry.get(plan["revision"])
    if (intent["strategy_revision_sha256"] != plan["revision"]
            or prior["sha256"] != plan["prior"] or revision["source_sha256"] != plan["source"]):
        raise ValueError("frozen inputs changed")
    digests = (m["sha256"], m["manifest_sha256"])
    with lab.queue._transaction() as db:
        state = db.execute("SELECT * FROM prospective_public_v1 WHERE intent=?",
                           (identifier,)).fetchone()
        if state["plan"] != row["plan"] or (state["dataset"] is not None and
                (state["dataset"], state["manifest"]) != digests):
            raise ValueError("a different dataset is already pinned")
        if state["result"] is not None:
            return _result(lab, state, plan)
        db.execute("UPDATE prospective_public_v1 SET dataset=?,manifest=? WHERE intent=?",
                   (*digests, identifier))
    deadline = monotonic() + MAX_WALL_SECONDS
    result = run_backtest(registry.source(plan["revision"]),
                          BacktestScope("binance", plan["symbol"], period, begin, end, end,
                                        MAX_ROWS, plan["tick_size"]),
                          bounded_history_pages(_rows(data.bars), MAX_PARTITION_ROWS),
                          inputs=revision["settings"]["parameters"], compact_ledger=True,
                          cancelled=lambda: monotonic() >= deadline)
    if result.source_sha256 != plan["source"] or result.bars != len(data.bars):
        raise ValueError("unexpected evaluation engine result")
    with lab.queue._transaction() as db:
        report = _put(lab, {"schema": "tradelab.prospective-public-diagnostic.v1",
                           "plan": row["plan"], "intent": identifier,
                           "dataset": digests[0], "manifest": digests[1],
                           "provenance": m["provenance"], "clock_authenticated": False,
                           "qualification": False, "independent_holdout": False,
                           "paper_eligible": False, "engine": plan["engine"],
                           "start": begin, "end": end, "bars": result.bars,
                           "fills": result.fills, "closed_trades": result.closed_trades})
        db.execute("UPDATE prospective_public_v1 SET result=? WHERE intent=? AND result IS NULL",
                   (report["sha256"], identifier))
        if db.execute("SELECT result FROM prospective_public_v1 WHERE intent=?",
                      (identifier,)).fetchone()[0] != report["sha256"]:
            raise ValueError("non-reproducible evaluation")
        return report


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("--root", required=True, type=Path)
    sub = cli.add_subparsers(dest="action", required=True)
    for name in ("freeze", "evaluate", "read"):
        cmd = sub.add_parser(name)
        cmd.add_argument("intent")
        if name == "freeze":
            cmd.add_argument("start", type=int)
            cmd.add_argument("end", type=int)
        if name == "evaluate":
            cmd.add_argument("csv", type=Path)
            cmd.add_argument("manifest", type=Path)
    args = cli.parse_args()
    try:
        lab = LocalLab(args.root)
        if args.action == "freeze":
            value = freeze(lab, args.intent, args.start, args.end)
        elif args.action == "evaluate":
            value = evaluate(lab, args.intent, args.csv, args.manifest)
        else:
            value = read(lab, args.intent)
    except (OSError, ValueError, RuntimeError):
        cli.exit(2, "local prospective evidence unavailable\n")
    print(canonical(value))


if __name__ == "__main__":
    main()
