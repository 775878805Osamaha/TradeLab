"""Identity of a draft + verified development seed, not a Pine execution."""
from hashlib import sha256
import json
import re

from market_data import load_dataset_bytes
from pipeline import canonical, scope

_NAMESPACE = "tradelab.experiment.intent.v1"
_PINS = ("strategy_revision_sha256", "development_plan_sha256", "development_data_sha256")
_MAX_RECORDED_INTENTS = 256


def _identity_sha(identity):
    return sha256(canonical(identity).encode()).hexdigest()


def identify(lab, revision, seed_job_id):
    registry = lab.strategy_registry()
    registry.source(revision)  # Verify frozen source, do not compile or execute it.
    seed = lab.queue.status(seed_job_id)
    if seed is None or seed["kind"] != "development":
        raise ValueError("known local development seed job required")

    plan_pin = seed["receipt_sha256"]
    dataset_pin = seed["input_sha256"]
    actual_scope = _verified_development_scope(lab, plan_pin, dataset_pin)
    if actual_scope != (seed["provider"], seed["symbol"], seed["timeframe"]):
        raise ValueError("development seed does not match its audited receipt")

    identity = {
        "namespace": _NAMESPACE,
        "strategy_revision_sha256": revision,
        "development_plan_sha256": plan_pin,
        "development_data_sha256": dataset_pin,
    }
    return {
        **identity,
        "experiment_sha256": _identity_sha(identity),
        "status": "intent_only",
        "seed_job_id": seed_job_id,
        "seed_job_state": seed["state"],
    }

def _verified_development(lab, plan_pin, dataset_pin):
    plan = json.loads(lab.get(plan_pin, max_bytes=512000))
    if type(plan) is not dict or plan.keys() != {"study_bars", "manifest", "receipt"}:
        raise ValueError("invalid development seed plan")
    study_bars = plan["study_bars"]
    if type(study_bars) is not int or study_bars < 500:
        raise ValueError("invalid development seed split")
    manifest = lab.get(plan["manifest"], max_bytes=131072)
    raw = lab.get(dataset_pin)
    data = load_dataset_bytes(raw, manifest)
    if (data.receipt != plan["receipt"] or data.receipt["sha256"] != dataset_pin
            or len(data.bars) != study_bars * 4 // 5):
        raise ValueError("development seed does not match its audited receipt")
    return data

def _verified_development_scope(lab, plan_pin, dataset_pin):
    return scope(_verified_development(lab, plan_pin, dataset_pin))


def load_verified_record(lab, identifier):
    """Recheck persisted development pins and return that exact immutable data."""
    receipt = read_record(lab, identifier)
    if receipt is None:
        raise ValueError("unknown local development intent")
    revision, plan, data = (receipt[field] for field in _PINS)
    with lab.queue._transaction() as db:
        admitted = db.execute(
            "SELECT provider, symbol, timeframe FROM research_jobs "
            "WHERE kind='development' AND receipt_sha256=? AND input_sha256=? "
            "ORDER BY job_id LIMIT 1", (plan, data)
        ).fetchone()
    if admitted is None:
        raise ValueError("known local development seed job required")
    lab.strategy_registry().source(revision)
    dataset = _verified_development(lab, plan, data)
    if scope(dataset) != tuple(admitted):
        raise ValueError("development seed does not match its audited receipt")
    return {**receipt, "artifacts_rechecked": True, "executed": False}, dataset

def verify_record(lab, identifier):
    return load_verified_record(lab, identifier)[0]


def record(lab, revision, seed_job_id):
    """Store only the verified identity, never results, source, or a job claim.

    Every request rechecks the pinned development dataset and plan, including
    deduplicated requests. Job state is observational and never persisted here.
    """
    proposal = identify(lab, revision, seed_job_id)
    identifier = proposal["experiment_sha256"]
    expected = tuple(proposal[field] for field in _PINS)
    with lab.queue._transaction() as db:
        db.execute("""CREATE TABLE IF NOT EXISTS development_intents_v1 (
            experiment_sha256 TEXT PRIMARY KEY NOT NULL,
            strategy_revision_sha256 TEXT NOT NULL,
            development_plan_sha256 TEXT NOT NULL,
            development_data_sha256 TEXT NOT NULL
        )""")
        row = db.execute(
            "SELECT strategy_revision_sha256, development_plan_sha256, "
            "development_data_sha256 FROM development_intents_v1 "
            "WHERE experiment_sha256=?", (identifier,),
        ).fetchone()
        inserted = row is None
        if inserted:
            total = db.execute("SELECT count(*) FROM development_intents_v1").fetchone()[0]
            if total >= _MAX_RECORDED_INTENTS:
                raise ValueError("local development intent quota reached")
            db.execute("INSERT INTO development_intents_v1 VALUES (?,?,?,?)",
                       (identifier, *expected))
        elif tuple(row) != expected:
            raise ValueError("development intent metadata integrity check failed")
    return {**proposal, "recorded": True, "new_record": inserted}

def read_record(lab, identifier):
    """Read an immutable receipt, not the current integrity of its artifacts."""
    if type(identifier) is not str or re.fullmatch(r"[0-9a-f]{64}", identifier) is None:
        raise ValueError("invalid development intent identity")
    with lab.queue._transaction() as db:
        if db.execute(
            "SELECT 1 FROM sqlite_master WHERE type='table' AND name='development_intents_v1'"
        ).fetchone() is None:
            return None
        row = db.execute(
            "SELECT strategy_revision_sha256, development_plan_sha256, "
            "development_data_sha256 FROM development_intents_v1 "
            "WHERE experiment_sha256=?", (identifier,),
        ).fetchone()
    if row is None:
        return None
    return _read_receipt(identifier, row)


def _read_receipt(identifier, pins):
    if (type(identifier) is not str or re.fullmatch(r"[0-9a-f]{64}", identifier) is None
            or any(type(value) is not str or re.fullmatch(r"[0-9a-f]{64}", value) is None
                   for value in pins)):
        raise ValueError("development intent metadata integrity check failed")
    identity = {"namespace": _NAMESPACE, **dict(zip(_PINS, pins, strict=True))}
    if _identity_sha(identity) != identifier:
        raise ValueError("development intent metadata integrity check failed")
    return {**identity, "experiment_sha256": identifier, "status": "intent_only",
            "recorded": True, "artifacts_rechecked": False}


def list_records(lab):
    """Return one bounded, verified metadata snapshot without opening artifacts."""
    with lab.queue._transaction() as db:
        table = db.execute(
            "SELECT 1 FROM sqlite_master WHERE type='table' AND name='development_intents_v1'"
        ).fetchone()
        rows = () if table is None else db.execute(
            "SELECT experiment_sha256, strategy_revision_sha256, development_plan_sha256, "
            "development_data_sha256 FROM development_intents_v1 "
            "ORDER BY experiment_sha256 LIMIT ?", (_MAX_RECORDED_INTENTS + 1,)
        ).fetchall()
    if len(rows) > _MAX_RECORDED_INTENTS:
        raise ValueError("local development intent quota exceeded")
    return {"schema": 1, "scope": "local_development_intent_metadata",
            "artifacts_rechecked": False, "executed": False,
            "intents": [_read_receipt(row[0], row[1:]) for row in rows]}
