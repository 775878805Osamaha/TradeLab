"""Measure one pinned gesture from an offline Android Perfetto FrameTimeline trace."""
from __future__ import annotations

import argparse
import csv
import hashlib
import io
import json
import math
from pathlib import Path
import re
import statistics
import subprocess

from .android_gesture_frames import PACKAGE, SHA256, TRACE_LIMIT, checked_settings

COLUMNS = (
    "ts", "dur", "app", "display", "jank", "present", "process", "layer",
    "compositor_matches", "compositor_present_ns", "loss_rows",
)
PROTOCOL = "android12-frametimeline-v2"
VIDEO_STATES = {"Early Present", "On-time Present", "Late Present"}


def _file_sha(path: Path) -> str:
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def _number(raw: object, title: str, *, zero: bool = False) -> int:
    if not isinstance(raw, str) or not re.fullmatch(r"[0-9]{1,19}", raw):
        raise ValueError(f"invalid {title}")
    number = int(raw)
    if not (0 if zero else 1) <= number < (1 << 63) - 1:
        raise ValueError(f"invalid {title}")
    return number


def capture_settings(raw: dict) -> dict:
    if not isinstance(raw, dict) or set(raw) != {
        "settings", "package", "layer", "start_ns", "end_ns", "trace_sha256",
    }:
        raise ValueError("exact FrameTimeline capture contract required")
    checked_settings(raw["settings"])
    if not isinstance(raw["package"], str) or not PACKAGE.fullmatch(raw["package"]):
        raise ValueError("an exact chart process package is required")
    if not isinstance(raw["layer"], str) or not 1 <= len(raw["layer"]) <= 500 or any(
        ord(char) < 32 for char in raw["layer"]
    ):
        raise ValueError("an exact, nonempty chart surface layer is required")
    for field in ("start_ns", "end_ns"):
        if type(raw[field]) is not int:
            raise ValueError("provide Perfetto clock nanosecond boundaries")
        _number(str(raw[field]), field)
    span = raw["end_ns"] - raw["start_ns"]
    if not 100_000_000 <= span <= 30_000_000_000:
        raise ValueError("single 0.1–30 second measured gesture required")
    if not isinstance(raw["trace_sha256"], str) or not SHA256.fullmatch(raw["trace_sha256"]):
        raise ValueError("independent raw trace pin required")
    return dict(raw)


def query(settings: dict) -> str:
    raw = capture_settings(settings)
    process, layer = ("'" + raw[key].replace("'", "''") + "'" for key in ("package", "layer"))
    return f"""WITH compositor AS (
  SELECT f.display_frame_token AS display, COUNT(*) AS matches,
         MAX(CASE WHEN f.dur > 0 AND f.present_type IN
             ('Early Present', 'On-time Present', 'Late Present')
             THEN f.ts + f.dur ELSE NULL END) AS present_ns
  FROM actual_frame_timeline_slice f
  JOIN process compositor_process ON f.upid = compositor_process.upid
  WHERE compositor_process.name = '/system/bin/surfaceflinger'
    AND COALESCE(f.surface_frame_token, 0) = 0 AND f.layer_name IS NULL
    AND f.display_frame_token > 0
  GROUP BY f.display_frame_token
)
SELECT a.ts AS ts, a.dur AS dur, a.surface_frame_token AS app,
  a.display_frame_token AS display, a.jank_type AS jank, a.present_type AS present,
  p.name AS process, a.layer_name AS layer,
  COALESCE(c.matches, 0) AS compositor_matches,
  COALESCE(c.present_ns, 0) AS compositor_present_ns,
  (SELECT COUNT(*) FROM stats
   WHERE value != 0 AND (severity IN ('data_loss', 'error') OR name IN
       ('traced_buf_chunks_overwritten', 'traced_buf_chunks_discarded',
        'ftrace_cpu_overrun_end'))) AS loss_rows
FROM actual_frame_timeline_slice a
JOIN process p ON a.upid = p.upid
LEFT JOIN compositor c ON a.display_frame_token = c.display
WHERE p.name = {process} AND a.layer_name = {layer}
  AND a.ts >= {raw["start_ns"]} AND a.ts < {raw["end_ns"]}
ORDER BY a.ts, a.surface_frame_token, a.display_frame_token;
"""


def summarize(frames_csv: bytes, raw: dict) -> dict:
    info = capture_settings(raw)
    if not 0 < len(frames_csv) <= TRACE_LIMIT:
        raise ValueError("empty or oversized FrameTimeline result")
    csv_reader = csv.DictReader(io.StringIO(frames_csv.decode("utf8"), newline=""))
    if tuple(csv_reader.fieldnames or []) != COLUMNS:
        raise ValueError("unexpected Perfetto columns")
    samples, seen_apps, presented_ids, histogram = [], set(), {}, {}
    start, end = info["start_ns"], info["end_ns"]
    drops = early = late = crossing = display_crossing = 0
    last = start
    for row in csv_reader:
        if (set(row) != set(COLUMNS) or row["process"] != info["package"]
                or row["layer"] != info["layer"]):
            raise ValueError("ambiguous rows or unrelated process/surface")
        if _number(row["loss_rows"], "trace-loss rows", zero=True):
            raise ValueError("Perfetto trace lost data or reports import errors")
        ts, dur, app, display = (_number(row[key], key, zero=key == "display")
                                  for key in COLUMNS[:4])
        if not last <= ts < end or app in seen_apps:
            raise ValueError("out-of-window or duplicate surface frame")
        last = ts
        seen_apps.add(app)
        if row["present"] not in VIDEO_STATES | {"Dropped Frame"} or not row["jank"]:
            raise ValueError("unknown presentation or jank classification")
        matches = _number(row["compositor_matches"], "compositor matches", zero=True)
        present_ns = _number(row["compositor_present_ns"], "compositor presentation", zero=True)
        dropped = row["present"] == "Dropped Frame"
        if not dropped:
            if not display or matches != 1 or present_ns < ts + dur:
                raise ValueError("presentation not uniquely proven by a valid SurfaceFlinger slice")
            if present_ns >= end:
                display_crossing += 1
            elif presented_ids.setdefault(display, present_ns) != present_ns:
                raise ValueError("conflicting presentation timestamp for a display token")
        if ts + dur > end:
            crossing += 1
            continue
        histogram[row["jank"]] = histogram.get(row["jank"], 0) + 1
        samples.append(dur)
        if dropped:
            drops += 1
        else:
            early += row["present"] == "Early Present"
            late += row["present"] == "Late Present"
    if not samples or not presented_ids:
        raise ValueError("no usable presented chart frames; verify instrumented layer and time bounds")
    samples.sort()
    duration = end - start
    refresh = info["settings"]["refresh_millihz"]
    presented_times = sorted(presented_ids.values())
    intervals = sorted(b - a for a, b in zip(presented_times, presented_times[1:]))
    if intervals and intervals[0] <= 0:
        raise ValueError("ambiguous simultaneous compositor presentations")
    # FrameTimeline duration is actual app-frame duration, not unique display vblank period.
    return {
        "protocol": PROTOCOL, "scope": "pinned chart app frames correlated to actual SurfaceFlinger presentations",
        "device_and_workload": info["settings"], "package": info["package"], "layer": info["layer"],
        "trace_sha256": info["trace_sha256"], "frames_csv_sha256": hashlib.sha256(frames_csv).hexdigest(),
        "window_duration_ms": duration / 1e6, "sampled_app_frames": len(samples),
        "crossing_end_excluded": crossing, "dropped_surface_frames": drops,
        "early_surface_frames": early, "late_surface_frames": late,
        "unique_display_tokens": len(presented_ids),
        "display_presentations_crossing_end_excluded": display_crossing,
        # A bounded app-start cohort is not device refresh rate. A chart update
        # started before the measured window is not counted, even if it presents in it.
        "charted_presentations_per_window_second": len(presented_ids) * 1e9 / duration,
        "median_presentation_interval_ms": statistics.median(intervals) / 1e6 if intervals else None,
        "p95_presentation_interval_ms": intervals[math.ceil(.95 * len(intervals)) - 1] / 1e6
        if len(intervals) >= 20 else None,
        "median_app_duration_ms": statistics.median(samples) / 1e6,
        "p95_app_duration_ms": samples[math.ceil(.95 * len(samples)) - 1] / 1e6 if len(samples) >= 20 else None,
        "p99_app_duration_ms": samples[math.ceil(.99 * len(samples)) - 1] / 1e6 if len(samples) >= 100 else None,
        "one_refresh_budget_ms": 1e6 / refresh,
        "app_duration_over_budget": sum(i * refresh > 10**12 for i in samples),
        "jank_reason_counts": histogram, "janky_app_frames": len(samples) - histogram.get("None", 0),
        "touch_to_present_ms": None,
        "touch_gap_reason": "requires an input event to actually presented chart update correlation",
        "ui_raster_load": None,
        "ui_raster_gap_reason": "requires thread scheduling data with verified process/thread attribution",
    }


def run(processor: Path, trace: Path, settings: dict, out: Path) -> dict:
    info = capture_settings(settings)
    if (_file_sha(trace) != info["trace_sha256"] or out.exists() or out.is_symlink()):
        raise ValueError("trace pin mismatch or preexisting evidence directory")
    out.mkdir(mode=0o700)
    sql = out / "frametimeline.sql"
    sql.write_text(query(info), encoding="utf8")
    with (out / "frames.csv").open("xb") as frame_file:
        subprocess.run([str(processor.resolve(strict=True)), "query", "--format", "csv",
                        "-f", str(sql.resolve()),
                        str(trace.resolve(strict=True))], stdout=frame_file, check=True, timeout=90)
    if _file_sha(trace) != info["trace_sha256"]:
        raise ValueError("original trace changed during export")
    with (out / "frames.csv").open("rb") as stream:
        frames = stream.read(TRACE_LIMIT + 1)
    receipt = summarize(frames, info)
    with (out / "receipt.json").open("x", encoding="utf8") as stream:
        json.dump(receipt, stream, indent=2, sort_keys=True)
        stream.write("\n")
    return receipt


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    for field in ("trace-processor", "trace", "settings", "new-output"):
        parser.add_argument("--" + field, required=True, type=Path)
    args = parser.parse_args()
    raw = args.settings.read_bytes()
    if len(raw) > 16_384:
        raise ValueError("oversized settings")
    print(json.dumps(run(args.trace_processor, args.trace, json.loads(raw), args.new_output), indent=2))


if __name__ == "__main__":
    main()
