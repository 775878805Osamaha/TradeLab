"""Compare two pinned Android FrameTimeline receipts without inventing touch metrics.

Offline and read-only. Use analyzer outputs for the same gesture/workload on
the same device. Hardware runs, UI/raster attribution and actual input-to-
present correlation must be acquired independently, never from synthetic tests.
"""
from __future__ import annotations

import argparse
import json
from math import isfinite
from pathlib import Path

from .android_frame_timeline import PROTOCOL
from .android_gesture_frames import PACKAGE, SHA256, checked_settings

_LIMIT = 262144
_FIELDS = (
    "charted_presentations_per_window_second", "median_app_duration_ms", "p95_app_duration_ms",
    "p99_app_duration_ms", "late_surface_frames", "dropped_surface_frames",
    "janky_app_frames", "app_duration_over_budget",
)


def _read(path: Path):
    with path.open("rb") as stream:
        data = stream.read(_LIMIT + 1)
    if len(data) > _LIMIT:
        raise ValueError("oversized motion receipt")
    return json.loads(data)


def _receipt(raw):
    if type(raw) is not dict or raw.get("protocol") != PROTOCOL:
        raise ValueError("expected Android FrameTimeline analyzer receipt")
    settings = checked_settings(raw.get("device_and_workload"))
    package = raw.get("package")
    if type(package) is not str or not PACKAGE.fullmatch(package):
        raise ValueError("untrusted Android package identity")
    for key in ("trace_sha256", "frames_csv_sha256"):
        if type(raw.get(key)) is not str or not SHA256.fullmatch(raw[key]):
            raise ValueError("missing trace or analyzed-frame fingerprint")
    count = raw.get("sampled_app_frames")
    if type(count) is not int or not 0 < count <= 30000:
        raise ValueError("invalid frame-sample count")
    window = raw.get("window_duration_ms")
    if type(window) not in (int, float) or not isfinite(window) or not 100 <= window <= 30000:
        raise ValueError("invalid capture duration")
    for i, key in enumerate(_FIELDS):
        v = raw.get(key)
        if i in (2, 3) and v is None:
            if count >= (20 if i == 2 else 100):
                raise ValueError("missing percentile above its sample floor")
            continue
        if (type(v) not in (int, float) or not isfinite(v) or v < 0 or
                i >= 4 and (type(v) is not int or v > count) or
                i in (2, 3) and count < (20 if i == 2 else 100)):
            raise ValueError("invalid metric or unsupported sample floor")
    return settings


def compare(reference, candidate):
    ref, cand = _receipt(reference), _receipt(candidate)
    differences = sorted(k for k in ref if ref[k] != cand[k])
    if differences:
        raise ValueError("incompatible conditions: " + ", ".join(differences))
    if (reference["package"] == candidate["package"] or
            reference["trace_sha256"] == candidate["trace_sha256"]):
        raise ValueError("independent application captures required")
    if reference["window_duration_ms"] != candidate["window_duration_ms"]:
        raise ValueError("gesture measurement windows must have exactly the same duration")
    delta = {}
    for key in _FIELDS:
        left, right = reference[key], candidate[key]
        if key in _FIELDS[4:]:
            # Rates are comparable even if the number of captured
            # samples differs between apps for the same time window.
            left = 100 * left / reference["sampled_app_frames"]
            right = 100 * right / candidate["sampled_app_frames"]
            key += "_percent"
        delta[key] = dict(reference=left, candidate=right,
                          candidate_minus_reference=None if left is None or right is None else right-left)
    return dict(protocol="tradelab-motion-pair-v2", settings=ref, metrics=delta,
                reference_trace_sha256=reference["trace_sha256"],
                candidate_trace_sha256=candidate["trace_sha256"],
                touch_to_present=None, ui_raster_load=None,
                estimated_one_frame_budget_ms=1e6/ref["refresh_millihz"],
                scope="paired measured FrameTimeline app durations and verified chart-presentation rate; no parity verdict")


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("reference", type=Path)
    cli.add_argument("candidate", type=Path)
    args = cli.parse_args()
    print(json.dumps(compare(_read(args.reference), _read(args.candidate)), indent=2, allow_nan=False))


if __name__ == "__main__":
    main()
