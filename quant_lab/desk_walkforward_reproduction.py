"""Reproduce a persisted fixed-catalog rolling diagnostic, without authorizing it."""
import argparse
import json
import sqlite3

from experiment_identity import load_verified_record
from intent_walkforward import _MAX_BARS, _MAX_BYTES, read
from pipeline import canonical
from quant_desk_evidence import _open_existing
from research_walkforward_stage14 import audit, verify_training_receipt
from research_worker_lease import ResearchWorkerBusy, own_research_worker


def reproduce(root, identifier):
    """Re-simulate every fold using its admitted development rows.

    This is deterministic repetition of the pinned simulation, not independent
    engine parity, independent Holdout qualification, or a run of the Pine draft.
    """
    with _open_existing(root) as lab, own_research_worker(lab):
        saved = read(lab, identifier)
        if saved is None:
            raise ValueError("existing rolling diagnostic required")
        doc = json.loads(saved["body"])
        recorded = doc["report"]
        if not 400 <= recorded["development"]["bar_count"] <= _MAX_BARS:
            raise ValueError("development diagnostic row budget exceeded")
        intent, data = load_verified_record(lab, identifier)
        if not 400 <= len(data.bars) <= _MAX_BARS:
            raise ValueError("development diagnostic row budget exceeded")
        plan = json.loads(lab.get(intent["development_plan_sha256"], max_bytes=_MAX_BYTES))
        verify_training_receipt(recorded, development=data)
        actual = audit(data, plan["study_bars"], training_mode="rolling",
                       compare_frozen=True, include_training_trials=True)
        if canonical(actual) != canonical(recorded):
            raise ValueError("persisted diagnostic disagrees with deterministic refit")
        folds = [
            {"ordinal": ordinal, "training_range": fold["training_range"],
             "excluded_embargo_range": fold["embargo_range"],
             "forward_scoring_range": fold["validation_range"],
             "train_trial_count": fold["reproduction"]["train_trial_count"]}
            for ordinal, fold in enumerate(actual["folds"], 1)
        ]
        return {"schema": "tradelab.quant.desk-walkforward-reproduction.v1",
                "scope": doc["scope"], "experiment_sha256": identifier,
                "receipt_sha256": saved["sha256"],
                "report_sha256": actual["report_sha256"],
                "development_data_sha256": intent["development_data_sha256"],
                "fold_range_semantics": "half_open_zero_based_development_rows",
                "folds": folds, "exact_reproduction": True,
                "intent_strategy_executed": False, "cross_engine_parity": False,
                "holdout_read": False, "qualification": False,
                "paper_eligible": False, "execution_allowed": False}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", required=True)
    parser.add_argument("experiment_sha256")
    args = parser.parse_args()
    try:
        result = reproduce(args.root, args.experiment_sha256)
    except ResearchWorkerBusy:
        parser.exit(2, "local research worker busy; retry after the running job finishes\n")
    except (OSError, ValueError, KeyError, sqlite3.Error):
        parser.error("local rolling diagnostic could not be reproduced")
    print(canonical(result))


if __name__ == "__main__":
    main()
