"""Audit an Android FrameTimeline receipt offline from a pinned CSV export.

This replays the summary arithmetic, not the Perfetto export or the captured
gesture. Nothing opens a device, uploads a trace, or alters the source files.
"""
from __future__ import annotations

import argparse
from hashlib import sha256
import json
from pathlib import Path
import stat

from .android_frame_timeline import summarize
from .android_gesture_frames import SHA256, TRACE_LIMIT

MAX_META = 64 * 1024
SCHEMA = "android12-frametimeline-offline-audit-v2"
TIMEBASE = "perfetto-trace-clock-ns"


def _load(path: Path, limit: int) -> bytes:
    info = path.lstat()
    if not stat.S_ISREG(info.st_mode) or not 0 < info.st_size <= limit:
        raise ValueError("nonregular, empty or oversized audit input")
    with path.open("rb") as src:
        data = src.read(limit + 1)
    if len(data) != info.st_size:
        raise ValueError("audit input changed size")
    return data


def _unique(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError("ambiguous duplicate JSON key")
        result[key] = value
    return result


def _strict(data):
    result = json.loads(data, object_pairs_hook=_unique)
    # Round-trip canonical JSON checks finite numbers and preserves distinctions
    # such as true vs 1, which ordinary Python dict equality would lose.
    json.dumps(result, allow_nan=False)
    return result


def _canonical(value):
    return json.dumps(value, sort_keys=True, separators=(",", ":"), allow_nan=False)


def audit(export: bytes, envelope: bytes, receipt: bytes, envelope_sha256: str) -> dict:
    if (not 0 < len(envelope) <= MAX_META or not 0 < len(receipt) <= MAX_META
            or not SHA256.fullmatch(envelope_sha256) or sha256(envelope).hexdigest() != envelope_sha256):
        raise ValueError("independent capture-envelope SHA-256 does not match")
    meta = _strict(envelope)
    if not isinstance(meta, dict) or set(meta) != {"capture", "frames_csv_sha256", "surface_kind", "timebase"}:
        raise ValueError("exact audit envelope required")
    if meta["timebase"] != TIMEBASE:
        raise ValueError("only one already-associated Perfetto trace clock is accepted")
    if meta["surface_kind"] != "non-surfaceview":
        raise ValueError("SurfaceView or unknown capture surface is not verified by this route")
    pin = meta["frames_csv_sha256"]
    if not isinstance(pin, str) or not SHA256.fullmatch(pin) or sha256(export).hexdigest() != pin:
        raise ValueError("independently pinned CSV export differs")
    derived = summarize(export, meta["capture"])
    alleged = _strict(receipt)
    if _canonical(derived) != _canonical(alleged):
        raise ValueError("receipt differs from pinned export, scope or declared capture")
    measurable = (
        "window_duration_ms", "sampled_app_frames", "crossing_end_excluded",
        "dropped_surface_frames", "early_surface_frames", "late_surface_frames",
        "unique_display_tokens", "charted_presentations_per_window_second",
        "display_presentations_crossing_end_excluded", "median_presentation_interval_ms",
        "p95_presentation_interval_ms", "median_app_duration_ms",
        "p95_app_duration_ms", "p99_app_duration_ms", "one_refresh_budget_ms",
        "app_duration_over_budget", "janky_app_frames",
    )
    return {
        "protocol": SCHEMA,
        "status": "offline_arithmetic_consistent_not_trace_attestation",
        "independently_pinned_envelope_sha256": envelope_sha256,
        "frames_csv_sha256": pin,
        "receipt_sha256": sha256(receipt).hexdigest(),
        "declared_surface": meta["surface_kind"],
        "declared_timebase": TIMEBASE,
        "raw_trace_validated": False,
        "surface_and_clock_association_validated": False,
        "same_gesture_or_drawing_parity_validated": False,
        "metrics": {field: derived[field] for field in measurable},
        "touch_to_present_ms": None,
        "ui_raster_load": None,
    }


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--export", required=True, type=Path)
    p.add_argument("--envelope", required=True, type=Path)
    p.add_argument("--receipt", required=True, type=Path)
    p.add_argument("--envelope-sha256", required=True)
    args = p.parse_args()
    print(json.dumps(audit(_load(args.export, TRACE_LIMIT), _load(args.envelope, MAX_META),
                          _load(args.receipt, MAX_META), args.envelope_sha256), indent=2, sort_keys=True))


if __name__ == "__main__":
    main()
