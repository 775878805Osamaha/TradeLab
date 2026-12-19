"""Owner-local research-only desk sessions over the canonical Quant Desk registry."""
import argparse
from concurrent.futures import FIRST_COMPLETED, ThreadPoolExecutor, wait
from hashlib import sha256
import json
import re
from time import monotonic

from experiment_identity import load_verified_record, read_record
from intent_backtest import read_report
from pipeline import canonical
from quant_desk_evidence import operational_capabilities, read_onchain_review
from research_worker_lease import own_research_worker
from role_market_scout import profile

_SCHEMA = "tradelab.quant.desk-agent-session.v1"
_ROUNDS = (
    {"scout": (), "rug": (), "whale": (), "shill": ()},
    {"signal": ("scout",), "exit": ("scout",)},
    {"sniper": ("scout", "signal", "exit"), "risk": ("signal", "exit")},
    {"chief": ("scout", "rug", "whale", "shill", "signal", "exit", "sniper", "risk")},
    {"journal": ("chief",)},
)
_MAX_SESSIONS = 256
_MAX_ARTIFACT = 32768
_AUTHORITY = {"qualification": False, "paper_eligible": False,
              "live_order_authority": False, "risk_approval": False}
_STATES = {"in_progress", "complete", "timed_out", "cancelled"}


def _hash(value):
    return sha256(canonical(value).encode()).hexdigest()


def _ensure_hash(value):
    if not isinstance(value, str) or not re.fullmatch("[0-9a-f]{64}", value):
        raise ValueError("invalid desk digest")


def _blob(lab, digest):
    _ensure_hash(digest)
    body = lab.get(digest, max_bytes=_MAX_ARTIFACT)
    item = json.loads(body)
    if not isinstance(item, dict) or canonical(item).encode() != body:
        raise ValueError("invalid canonical desk artifact")
    return item


def _save(lab, item):
    body = canonical(item).encode()
    if len(body) > _MAX_ARTIFACT:
        raise ValueError("desk artifact exceeds quota")
    return lab.put(body)


def _tables(db):
    db.execute("""CREATE TABLE IF NOT EXISTS desk_agent_sessions_v1 (
               id TEXT PRIMARY KEY NOT NULL, intent TEXT NOT NULL, state TEXT NOT NULL)""")
    db.execute("""CREATE TABLE IF NOT EXISTS desk_agent_steps_v1 (
               id TEXT NOT NULL, ordinal INTEGER NOT NULL, digest TEXT NOT NULL,
               PRIMARY KEY (id, ordinal), FOREIGN KEY (id) REFERENCES desk_agent_sessions_v1(id))""")


def _inputs(lab, identifier, onchain):
    intent, dataset = load_verified_record(lab, identifier)
    scout = profile(lab, identifier, dataset)
    backtest = read_report(lab, identifier)
    backtest_hash = backtest["sha256"] if backtest else None
    supplemental = None
    if onchain is not None:
        if not isinstance(onchain, dict) or "mint_capture" not in onchain:
            raise ValueError("original on-chain capture and independently retained pins required")
        # Separate chain context; no trusted association with this Spot symbol.
        supplemental = _save(lab, read_onchain_review(**onchain))
    assignments = operational_capabilities()["capabilities"]
    return {"schema": _SCHEMA, "experiment_sha256": identifier,
            "strategy_revision_sha256": intent["strategy_revision_sha256"],
            "data_sha256": intent["development_data_sha256"],
            "symbol": dataset.receipt["symbol"], "timeframe": dataset.receipt["timeframe"],
            "scope": "local_binance_spot_development_only",
            "observed_through": dataset.bars[-1].close_time.isoformat(),
            "scout_sha256": scout, "pine_backtest_sha256": backtest_hash,
            "supplemental_onchain_review_sha256": supplemental,
            "role_ids": {c["alias"]: c["roles"] for c in assignments},
            **_AUTHORITY}


def _op(alias, captures, parents):
    """Pure, bounded local role analysis. No database, network, tools or orders."""
    def opinion(status, disposition, codes, evidence=None, details=None):
        return {"status": status, "disposition": disposition, "reason_codes": codes,
                "evidence_sha256": list(evidence or ()), "details": details or {}}

    scout = captures["scout"]
    pine = captures["pine"]
    onchain = captures["onchain"]
    if alias == "scout":
        return opinion("evaluated", "historical_market_profile", ["closed_ohlcv_only"],
                       (captures["scout_hash"],), scout["metrics"])
    if alias in {"rug", "whale"}:
        if onchain is None:
            return opinion("blocked", "unknown", ["no_verified_onchain_capture"])
        witness = next(x for x in onchain["timeline"] if x["alias"] == alias)
        return opinion("evaluated", "separate_solana_context",
                       ["no_verified_spot_to_mint_association"],
                       (captures["onchain_hash"], witness["artifact_sha256"]),
                       {"source_disposition": witness["disposition"]})
    if alias == "shill":
        return opinion("blocked", "unknown", ["no_admitted_news_or_sentiment_source"])
    if alias == "signal":
        if pine is None or pine.get("executed") is not True or pine.get("status") != "BACKTESTED":
            return opinion("blocked", "unknown", ["verified_pine_execution_missing"])
        metrics = pine["backtest"]
        return opinion("evaluated", "historical_pine_execution", ["development_not_live_signal"],
                       (captures["pine_hash"],),
                       {k: metrics[k] for k in ("bars", "fills", "closed_trades")})
    if alias == "exit":
        if pine is None or pine.get("status") != "BACKTESTED":
            return opinion("blocked", "unknown", ["verified_pine_execution_missing"])
        return opinion("evaluated", "historical_exit_stress_evidence",
                       ["only_observed_simulation", "no_exit_order"],
                       (captures["pine_hash"], captures["scout_hash"]),
                       {"atr14_price_units": scout["metrics"]["atr14_simple_price_units"],
                        "historical_drawdown": pine["backtest"].get("max_drawdown")})
    if alias == "sniper":
        potential = parents["signal"]["details"].get("closed_trades", 0) > 0
        return opinion("evaluated", "propose_candidate" if potential else "defer",
                       ["closed_trade_observed" if potential else "no_closed_trade_evidence"],
                       details={"subject": "advance_candidate", "permission": "research_only"})
    if alias == "risk":
        return opinion("evaluated", "veto", ["development_only", "independent_validation_absent",
                                           "no_execution_authority"],
                       details={"subject": "advance_candidate", "execution_veto": True})
    if alias == "chief":
        disputes = ([{"subject": "advance_candidate", "support": "sniper", "objection": "risk"}]
                    if parents["sniper"]["disposition"] == "propose_candidate" else [])
        return opinion("evaluated", "further_research_only" if disputes else "defer",
                       ["risk_veto_stands"], details={"conflicts": disputes,
                                                     "required_next": "independent_validation"})
    if alias == "journal":
        return opinion("evaluated", "audit_record", ["no_order_created"],
                       details={"decision": parents["chief"]["disposition"]})
    raise ValueError("unknown desk role")


def read(lab, session_id):
    """Reopen pinned checkpoints. Missing sessions return None; corruption fails closed."""
    _ensure_hash(session_id)
    with lab.queue._transaction() as db:
        if db.execute("SELECT 1 FROM sqlite_master WHERE name='desk_agent_sessions_v1'").fetchone() is None:
            return None
        row = db.execute("SELECT intent,state FROM desk_agent_sessions_v1 WHERE id=?",
                         (session_id,)).fetchone()
        if row is None:
            return None
        index = db.execute("SELECT ordinal,digest FROM desk_agent_steps_v1 WHERE id=? ORDER BY ordinal",
                           (session_id,)).fetchall()
    context = _blob(lab, session_id)
    intent = read_record(lab, row[0])
    if (context.get("schema") != _SCHEMA or context.get("experiment_sha256") != row[0]
            or context.get("scope") != "local_binance_spot_development_only" or intent is None
            or context.get("strategy_revision_sha256") != intent["strategy_revision_sha256"]
            or context.get("data_sha256") != intent["development_data_sha256"]
            or any(context.get(k) is not False for k in _AUTHORITY) or row[1] not in _STATES):
        raise ValueError("invalid desk session pins")
    flat = list((alias, deps) for group in _ROUNDS for alias, deps in group.items())
    boundaries = {sum(len(group) for group in _ROUNDS[:i]) for i in range(len(_ROUNDS) + 1)}
    if len(index) not in boundaries or (row[1] == "complete") != (len(index) == len(flat)):
        raise ValueError("inconsistent desk checkpoint count")
    previous, stored = session_id, {}
    for i, (ordinal, digest) in enumerate(index):
        item = _blob(lab, digest)
        alias, dependencies = flat[i]
        expected = {name: stored[name]["artifact_sha256"] for name in dependencies}
        if (ordinal != i or item.get("sequence") != i or item.get("alias") != alias
                or item.get("session_sha256") != session_id or item.get("previous_sha256") != previous
                or item.get("consumed") != expected or item.get("kind") != "deterministic_local"
                or item.get("status") not in {"evaluated", "blocked"}
                or item.get("roles") != context["role_ids"][alias]
                or any(item.get(k) is not False for k in _AUTHORITY)):
            raise ValueError("invalid desk checkpoint chain")
        previous = digest
        stored[alias] = {**item, "artifact_sha256": digest}
    return {"session_sha256": session_id, "state": row[1], "context": context,
            "opinions": list(stored.values()), **_AUTHORITY}


def run(lab, experiment_id, *, timeout_seconds=20, cancelled=lambda: False, onchain=None,
        session_id=None):
    """Run or resume immutable development research. Workers cannot persist actions."""
    if type(timeout_seconds) not in (int, float) or not 0 < timeout_seconds <= 60:
        raise ValueError("invalid desk runtime deadline")
    deadline = monotonic() + timeout_seconds

    def stop():
        return "cancelled" if cancelled() else ("timed_out" if monotonic() >= deadline else None)

    with own_research_worker(lab):
        _ensure_hash(experiment_id)
        state = None
        if session_id is None:
            if stop():
                raise ValueError("desk stopped before session registration")
            context = _inputs(lab, experiment_id, onchain)
            session_id = _hash(context)
            state = read(lab, session_id)
            if state is None:
                with lab.queue._transaction() as db:
                    _tables(db)
                    if db.execute("SELECT count(*) FROM desk_agent_sessions_v1").fetchone()[0] >= _MAX_SESSIONS:
                        raise ValueError("local desk session quota reached")
                    if _save(lab, context) != session_id:
                        raise ValueError("invalid desk storage fingerprint")
                    db.execute("INSERT INTO desk_agent_sessions_v1 VALUES (?,?,?)",
                               (session_id, experiment_id, "in_progress"))
                state = read(lab, session_id)
        else:
            if onchain is not None:
                raise ValueError("resume cannot replace input evidence")
            state = read(lab, session_id)
            if state is None or state["context"]["experiment_sha256"] != experiment_id:
                raise ValueError("unknown desk session for this intent")
        if state["state"] == "complete":
            return state

        context = state["context"]
        captures = {}
        for key, field in (("scout", "scout_sha256"), ("pine", "pine_backtest_sha256"),
                           ("onchain", "supplemental_onchain_review_sha256")):
            captures[key + "_hash"] = context[field]
            captures[key] = _blob(lab, context[field]) if context[field] is not None else None

        stored = {item["alias"]: item for item in state["opinions"]}
        previous = state["opinions"][-1]["artifact_sha256"] if stored else session_id
        halted = stop()
        for group in _ROUNDS:
            if set(group) <= stored.keys():
                continue
            if halted:
                break
            executor = ThreadPoolExecutor(max_workers=4)
            try:
                futures = {alias: executor.submit(_op, alias, captures, {k: stored[k] for k in deps})
                           for alias, deps in group.items()}
                pending = set(futures.values())
                while pending and not (halted := stop()):
                    done, pending = wait(pending, timeout=0.025, return_when=FIRST_COMPLETED)
                    for task in done:
                        task.result()
                halted = halted or stop()
                if halted:
                    break
                staged = []
                for alias, deps in group.items():
                    item = {**futures[alias].result(), "sequence": len(stored) + len(staged),
                            "session_sha256": session_id, "previous_sha256": previous, "alias": alias,
                            "roles": context["role_ids"][alias], "kind": "deterministic_local",
                            "consumed": {k: stored[k]["artifact_sha256"] for k in deps}, **_AUTHORITY}
                    previous = _save(lab, item)
                    staged.append({**item, "artifact_sha256": previous})
                if (halted := stop()):
                    break
                complete = "journal" in group
                with lab.queue._transaction() as db:
                    db.executemany("INSERT INTO desk_agent_steps_v1 VALUES (?,?,?)",
                                   [(session_id, x["sequence"], x["artifact_sha256"]) for x in staged])
                    db.execute("UPDATE desk_agent_sessions_v1 SET state=? WHERE id=?",
                               ("complete" if complete else "in_progress", session_id))
                stored.update((x["alias"], x) for x in staged)
            finally:
                executor.shutdown(wait=not bool(halted), cancel_futures=True)
        if halted and len(stored) < sum(map(len, _ROUNDS)):
            with lab.queue._transaction() as db:
                db.execute("UPDATE desk_agent_sessions_v1 SET state=? WHERE id=?", (halted, session_id))
        return read(lab, session_id)


def main():
    from local_worker import LocalLab

    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", required=True)
    sub = parser.add_subparsers(dest="command", required=True)
    play = sub.add_parser("run")
    play.add_argument("intent")
    play.add_argument("--resume")
    play.add_argument("--timeout", type=float, default=20)
    sub.add_parser("read").add_argument("session")
    args = parser.parse_args()
    lab = LocalLab(args.root)
    try:
        result = (run(lab, args.intent, session_id=args.resume, timeout_seconds=args.timeout)
                  if args.command == "run" else read(lab, args.session))
    except (ValueError, OSError) as error:
        parser.exit(2, f"{error}\n")
    print(canonical(result))


if __name__ == "__main__":
    main()
