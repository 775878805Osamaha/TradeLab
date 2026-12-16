"""Identity of a draft + verified development seed, not a Pine execution."""
from hashlib import sha256
import json

from market_data import load_dataset
from pipeline import canonical, scope


def identify(lab, revision, seed_job_id):
    registry = lab.strategy_registry()
    registry.source(revision)  # Verify frozen source, do not compile or execute it.
    seed = lab.queue.status(seed_job_id)
    if seed is None or seed["kind"] != "development":
        raise ValueError("known local development seed job required")

    plan_pin = seed["receipt_sha256"]
    dataset_pin = seed["input_sha256"]
    plan = json.loads(lab.get(plan_pin, max_bytes=512000))
    if type(plan) is not dict or plan.keys() != {"study_bars", "manifest", "receipt"}:
        raise ValueError("invalid development seed plan")
    study_bars = plan["study_bars"]
    if type(study_bars) is not int or study_bars < 500:
        raise ValueError("invalid development seed split")
    lab.get(dataset_pin)
    lab.get(plan["manifest"], max_bytes=131072)
    data = load_dataset(lab.root / dataset_pin, lab.root / plan["manifest"])
    if (data.receipt != plan["receipt"] or data.receipt["sha256"] != dataset_pin
            or scope(data) != (seed["provider"], seed["symbol"], seed["timeframe"])
            or len(data.bars) != study_bars * 4 // 5):
        raise ValueError("development seed does not match its audited receipt")

    identity = {
        "namespace": "tradelab.experiment.intent.v1",
        "strategy_revision_sha256": revision,
        "development_plan_sha256": plan_pin,
        "development_data_sha256": dataset_pin,
    }
    return {
        **identity,
        "experiment_sha256": sha256(canonical(identity).encode()).hexdigest(),
        "status": "intent_only",
        "seed_job_id": seed_job_id,
        "seed_job_state": seed["state"],
    }
