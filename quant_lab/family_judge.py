"""Owner-only final evaluator for registered families; never accepts orders.

Run under the same separate owner account and shared ledger as the legacy judge.
Development code does not call this entry point. A supplied report is never
enough: the owner process reruns training and validation from pinned inputs.
"""
from __future__ import annotations

import argparse
from dataclasses import asdict
from hashlib import sha256
import json
import os
from pathlib import Path
import re
import stat

from lab import POLICY, score
from market_data import load_dataset
from pipeline import _evaluate_final, canonical, digest
from research_families import catalog, development_families, positions, simulate_family


ENGINE = "tradelab_families_next_open_v1"
_SHA = re.compile(r"[0-9a-f]{64}")


def _pin(value):
    if not isinstance(value, str) or not _SHA.fullmatch(value):
        raise ValueError("expected full lowercase SHA-256 pin")
    return value


def _match(dataset, csv_sha, manifest_sha):
    if (dataset.receipt["sha256"] != _pin(csv_sha)
            or dataset.receipt["manifest_sha256"] != _pin(manifest_sha)):
        raise ValueError("market files do not match owner pins")


def _qualified(report, planned_bars):
    ideas = catalog()
    if (report.get("stage") != "development_families_v1"
            or report.get("execution") != "offline_only"
            or report.get("policy") != asdict(POLICY)
            or report.get("variants_tested") != len(ideas)
            or report.get("risk_approval") is not False
            or report.get("live_trading") is not False
            or report.get("planned_bars") != planned_bars
            or report.get("validation_bars") != planned_bars*4//5-planned_bars*3//5):
        raise ValueError("unknown development protocol")
    if report["selected"] is not None:
        raise ValueError("legacy strategy channel must stay empty")
    passed = [row for row in report["candidates"] if row["validation"]["passed"] is True]
    if not passed:
        raise ValueError("no validation survivor; final holdout was not opened")
    # Deterministic and independent of any final dataset; fixed tie-break.
    winner = min(passed,key=lambda row: (-score(row["validation"]["cost_scenarios"]["2.0"]),
                                         canonical(row["idea"])))
    for idea in ideas:
        if asdict(idea) == winner["idea"]:
            return idea
    raise ValueError("candidate is outside the registered search space")


def _private_boundary(ledger):
    ledger = Path(ledger)
    directory = ledger.parent.lstat()
    if (not stat.S_ISDIR(directory.st_mode) or directory.st_mode & 0o077
            or directory.st_uid != os.getuid()):
        raise ValueError("shared judge ledger must be in an owner-only directory (0700)")
    if ledger.is_symlink():
        raise ValueError("judge ledger may not be a symlink")
    if ledger.exists():
        mode = ledger.lstat()
        if (not stat.S_ISREG(mode.st_mode) or mode.st_mode & 0o077
                or mode.st_uid != os.getuid()):
            raise ValueError("judge ledger must be a private regular file")
    return ledger


def evaluate(development_csv, development_manifest, final_csv, final_manifest, *,
             study_bars, development_sha, development_manifest_sha,
             development_report_sha, final_sha, final_manifest_sha, ledger):
    for h in (development_sha,development_manifest_sha,development_report_sha,
              final_sha,final_manifest_sha):
        _pin(h)
    ledger = _private_boundary(ledger)
    observed = load_dataset(development_csv,development_manifest)
    _match(observed,development_sha,development_manifest_sha)
    report = development_families(observed,study_bars)
    if digest(report) != development_report_sha:
        raise ValueError("recomputed development report differs from owner pin")
    idea = _qualified(report,study_bars)
    # All development gates, source pins and deterministic selection pass
    # before any access to the final manifest or CSV.
    frozen = {**report,"selected":asdict(idea),
              "final_bars":study_bars-study_bars*4//5,
              "original_development_sha256":development_report_sha}
    end = load_dataset(final_csv,final_manifest)
    _match(end,final_sha,final_manifest_sha)
    result = _evaluate_final(end,frozen,ledger,idea=idea,engine=ENGINE,
                             signal_fn=positions,simulator=simulate_family)
    return {**result,"original_development_sha256":development_report_sha,
            "risk_approval":False,"execution_allowed":False}


def main():
    p = argparse.ArgumentParser(description=__doc__)
    for name in ("development_csv","development_manifest","final_csv","final_manifest"):
        p.add_argument(name,type=Path)
    p.add_argument("--study-bars",type=int,required=True)
    for name in ("development-sha","development-manifest-sha","development-report-sha",
                 "final-sha","final-manifest-sha"):
        p.add_argument("--"+name,required=True)
    p.add_argument("--ledger",type=Path,required=True)
    p.add_argument("--output",type=Path,required=True)
    args = vars(p.parse_args())
    output = args.pop("output")
    try:
        # Reserve output before consuming a one-shot holdout; remove it only
        # on a failed invocation, never overwrite prior evidence.
        fd = os.open(output,os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW,0o600)
        try:
            with os.fdopen(fd,"w",encoding="utf-8") as f:
                f.write(json.dumps(evaluate(**args),indent=2,allow_nan=False)+"\n")
                f.flush()
                os.fsync(f.fileno())
        except Exception:
            if output.stat().st_size == 0:
                output.unlink()
            raise
    except (OSError,TypeError,ValueError,KeyError) as exc:
        p.error(str(exc))


if __name__ == "__main__":
    main()
