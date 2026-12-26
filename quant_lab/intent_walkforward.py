"""Owner-local family refit diagnostics on admitted development artifacts only."""
import argparse
import json
from hashlib import sha256
from pathlib import Path

from experiment_identity import load_verified_record, read_record
from pipeline import canonical
from research_worker_lease import ResearchWorkerBusy, own_research_worker
from research_walkforward_stage14 import audit, verify_training_receipt

_SCHEMA = "tradelab.quant.intent-walkforward.v1"
_MAX_BARS = 4_000
_MAX_BYTES = 512_000
# The calculation protocol did not change when the launcher gained a lease.
_PRE_LEASE_ADAPTER = "fdcfc8a523ebf00113743729aa1b51707b85bad0ab988a3adea599062add3f42"


def _pin():
    # This fingerprints the source of the whole fixed-catalog protocol, not
    # the strategy attached to the intent (which is not executed here).
    roots = Path(__file__).parent
    files = ("intent_walkforward.py", "lab.py", "market_data.py",
             "research_families.py", "research_walkforward_stage14.py")
    return {name: sha256((roots / name).read_bytes()).hexdigest() for name in files}


def _pins_match(record):
    pins = _pin()
    legacy = {**pins, "intent_walkforward.py": _PRE_LEASE_ADAPTER}
    return record == pins or record == legacy


def read(lab, identifier):
    intent = read_record(lab, identifier)
    if intent is None:
        raise ValueError("unknown local development intent")
    with lab.queue._transaction() as db:
        if not db.execute("SELECT 1 FROM sqlite_master WHERE type='table' "
                          "AND name='intent_walkforward_v1'").fetchone():
            return None
        found = db.execute("SELECT digest FROM intent_walkforward_v1 WHERE id=?",
                           (identifier,)).fetchone()
    if found is None:
        return None
    body = lab.get(found[0], max_bytes=_MAX_BYTES).decode()
    doc = json.loads(body)
    if (type(doc) is not dict or doc.get("schema") != _SCHEMA
            or doc.get("experiment_sha256") != identifier
            or doc.get("development_plan_sha256") != intent["development_plan_sha256"]
            or doc.get("development_data_sha256") != intent["development_data_sha256"]
            or not _pins_match(doc.get("engine_sources"))
            or doc.get("scope") != "fixed_catalog_development_not_intent_strategy"
            or any(doc.get(k) is not False for k in ("qualification", "paper_eligible"))):
        raise ValueError("walk-forward evidence linkage mismatch")
    report = doc.get("report")
    verify_training_receipt(report)
    if report["development"].get("sha256") != intent["development_data_sha256"]:
        raise ValueError("walk-forward report and admitted data mismatch")
    return {"body": body, "sha256": found[0]}


def run(lab, identifier):
    existing = read(lab, identifier)
    if existing is not None:
        return existing
    with own_research_worker(lab):
        # A competing command may have finished between the first read and
        # lease acquisition. Never refit an already-persisted diagnostic.
        existing = read(lab, identifier)
        if existing is not None:
            return existing
        return _run_owned(lab, identifier)


def _run_owned(lab, identifier):
    intent, data = load_verified_record(lab, identifier)
    if not 400 <= len(data.bars) <= _MAX_BARS:
        raise ValueError("development diagnostic row budget exceeded")
    plan = json.loads(lab.get(intent["development_plan_sha256"], max_bytes=_MAX_BYTES))
    report = audit(data, plan["study_bars"], training_mode="rolling",
                   compare_frozen=True, include_training_trials=True)
    verify_training_receipt(report, development=data)
    doc = {"schema": _SCHEMA, "experiment_sha256": identifier,
           "scope": "fixed_catalog_development_not_intent_strategy",
           "development_plan_sha256": intent["development_plan_sha256"],
           "development_data_sha256": intent["development_data_sha256"],
           "engine_sources": _pin(), "report": report,
           "qualification": False, "paper_eligible": False}
    body = canonical(doc)
    raw = body.encode()
    if len(raw) > _MAX_BYTES:
        raise ValueError("walk-forward evidence exceeds its storage budget")
    digest = lab.put(raw)
    with lab.queue._transaction() as db:
        db.execute("CREATE TABLE IF NOT EXISTS intent_walkforward_v1 "
                   "(id TEXT PRIMARY KEY NOT NULL, digest TEXT NOT NULL)")
        db.execute("INSERT OR IGNORE INTO intent_walkforward_v1 VALUES (?,?)",
                   (identifier, digest))
        found = db.execute("SELECT digest FROM intent_walkforward_v1 WHERE id=?",
                           (identifier,)).fetchone()
        if found[0] != digest:
            raise ValueError("walk-forward evidence changed for the same intent")
    return {"body": body, "sha256": digest}


def main():
    from local_worker import LocalLab
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", required=True, type=Path)
    parser.add_argument("action", choices=("run", "read"))
    parser.add_argument("experiment_sha256")
    args = parser.parse_args()
    try:
        report = (run if args.action == "run" else read)(
            LocalLab(args.root), args.experiment_sha256)
    except ResearchWorkerBusy:
        parser.exit(2, "local research worker busy; retry after the running job finishes\n")
    except (OSError, ValueError, KeyError):
        parser.error("local walk-forward evidence unavailable")
    print(canonical(report))


if __name__ == "__main__":
    main()
