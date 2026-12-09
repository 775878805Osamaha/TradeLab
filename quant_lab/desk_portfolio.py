"""Bind offline portfolio diagnostics to explicitly pinned development artifacts."""
from dataclasses import dataclass
from pathlib import Path

from lab import Idea
from market_data import load_dataset
from portfolio_research import AllocationBlocked, allocate, returns_for_strategy


@dataclass(frozen=True)
class PortfolioInput:
    csv: Path
    manifest: Path
    csv_sha256: str
    manifest_sha256: str


def run_diagnostic(primary, additional, *, study_bars):
    """Fit only on study train; evaluate on development validation, not final."""
    sources = (primary, *tuple(additional))
    if not 2 <= len(sources) <= 8:
        raise AllocationBlocked("diagnostic requires 2–8 owner-pinned development sources")
    expected_rows = study_bars * 4 // 5
    train_rows = study_bars * 3 // 5
    sleeves = []
    for index, source in enumerate(sources):
        data = load_dataset(source.csv, source.manifest)
        if (len(data.bars) != expected_rows or
                data.receipt["sha256"] != source.csv_sha256 or
                data.receipt["manifest_sha256"] != source.manifest_sha256):
            raise AllocationBlocked("portfolio input differs from pinned development partition")
        # One fixed rule per source. No candidate selection or retuning here.
        sleeves.append(returns_for_strategy(data, Idea(4, 10, 0.), strategy_id=f"diagnostic-{index+1}"))
    report = allocate(sleeves, train_through=sleeves[0].closes[train_rows-1])
    if (report["risk_approval"] is not False or report["execution_allowed"] is not False
            or report["evaluation"]["weights_refit"] is not False):
        raise RuntimeError("portfolio diagnostic unexpectedly exceeded development scope")
    return {**report, "scope": "pinned_development_validation_only",
            "final_holdout_used": False, "study_bars": study_bars}
