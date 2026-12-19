"""Compare two independent raster traces against the same archived pixels.

The three reports must share the same native byte and input data receipts.
Sample loss stays visible. Do not select a profile only on its observed
subset or treat a contaminated archived JPEG as native parity evidence.
"""
import argparse
import json
from pathlib import Path
from statistics import median

from native_chart_viewport import checked_file

FIELDS = ("tip_center_x", "top_y", "bottom_y", "silhouette_width_px")


def traces(report):
    valid = {}
    for i, row in enumerate(report["rows"]):
        if type(row["index"]) is not int or row["index"] != i:
            raise ValueError("Unexpected raster row chronology")
        if row["status"] == "silhouettes_measured":
            if any(key not in row["delta"] for key in FIELDS):
                raise ValueError("Incomplete independent measurement")
            valid[i] = row
    if len(report["rows"]) != report["total_candles"]:
        raise ValueError("Raster row count differs")
    return valid


def report_stats(report):
    return {key: report[key] for key in (
        "counts", "body_pairs_measurable", "max_abs_silhouette_delta",
        "median_abs_silhouette_delta",
    )}


def paired_compare(prior, baseline, trial):
    all_reports = (prior, baseline, trial)
    for key in ("reference_sha256", "data_sha256", "total_candles", "status"):
        if len({report[key] for report in all_reports}) != 1:
            raise ValueError(f"Raster runs disagree on {key}")
    if prior["candidate_sha256"] != baseline["candidate_sha256"]:
        raise ValueError("Frozen and revised baseline pixels changed")
    if prior["region_sha256"] == baseline["region_sha256"]:
        raise ValueError("Revised region not distinguished from frozen result")
    if trial["region_sha256"] != baseline["region_sha256"]:
        raise ValueError("A/B must use identical eligibility masks")
    frozen, ref, opt = [traces(report) for report in all_reports]
    common = sorted(ref.keys() & opt.keys())
    if any(ref[i]["native"] != opt[i]["native"] or ref[i]["search_box"] != opt[i]["search_box"]
           for i in common):
        raise ValueError("Underlying native traces or fences changed")
    compare = {}
    for field in FIELDS:
        before = [abs(ref[i]["delta"][field]) for i in common]
        after = [abs(opt[i]["delta"][field]) for i in common]
        compare[field] = {
            "baseline_median_abs_px": median(before),
            "trial_median_abs_px": median(after),
            "baseline_max_abs_px": max(before),
            "trial_max_abs_px": max(after),
            "closer": sum(a < b for a, b in zip(after, before)),
            "further": sum(a > b for a, b in zip(after, before)),
            "equal": sum(a == b for a, b in zip(after, before)),
        } if common else None
    return {
        "gate": "archived_same_feed_jpeg_not_pixel_parity",
        "paired": len(common),
        "paired_moves": compare,
        "scope": "Independent measured silhouettes on the revised mask's intersection; never fill unavailable body geometry",
        "only_baseline": sorted(ref.keys() - opt.keys()),
        "only_trial": sorted(opt.keys() - ref.keys()),
        "removed_since_frozen": sorted(frozen.keys() - ref.keys()),
        "new_since_frozen": sorted(ref.keys() - frozen.keys()),
        "frozen_stage20": report_stats(prior),
        "revised_baseline": report_stats(baseline),
        "trial": report_stats(trial),
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("prior", "baseline", "trial"):
        parser.add_argument(name, type=Path)
    args = parser.parse_args()
    result = paired_compare(*(json.loads(checked_file(item)) for item in (args.prior, args.baseline, args.trial)))
    print(json.dumps(result, allow_nan=False, indent=2))


if __name__ == "__main__":
    main()
