"""Audit UI/raster scheduled CPU in a pinned native Perfetto gesture window.

Attribution is by exact process and Linux thread id plus operator-verified
label; label inference and synthetic touch-to-present estimates are excluded.
"""
from __future__ import annotations

import argparse
import csv
from hashlib import sha256
import io
import json
from pathlib import Path
import subprocess

from .android_frame_timeline import _file_sha, _number, capture_settings
from .android_gesture_frames import TRACE_LIMIT

RAW_TRACE_LIMIT = 48 * 1024 * 1024

COLUMNS = ("tid", "name", "upid", "utid", "ts", "dur", "cpu",
           "process", "trace_loss")


def _checked(raw):
    if type(raw) is not dict or set(raw) != {"frame_capture", "roles"}:
        raise ValueError("Expected a pinned gesture with explicit thread attribution")
    capture = capture_settings(raw["frame_capture"])
    roles = raw["roles"]
    if type(roles) is not dict or set(roles) != {"ui", "raster"}:
        raise ValueError("Verify UI and raster thread identities independently")
    ids = set()
    for role in roles.values():
        if (type(role) is not dict or set(role) != {"tid", "name"}
                or type(role["tid"]) is not int or not 1 <= role["tid"] < 2**31
                or type(role["name"]) is not str or not 1 <= len(role["name"]) <= 120
                or any(ord(ch) < 32 for ch in role["name"])):
            raise ValueError("Invalid thread id or exact captured name")
        ids.add(role["tid"])
    if len(ids) != 2:
        raise ValueError("UI and raster require different threads")
    return capture, roles


def query(raw):
    capture, roles = _checked(raw)
    process = "'" + capture["package"].replace("'", "''") + "'"
    ids = ", ".join(str(roles[k]["tid"]) for k in ("ui", "raster"))
    start, end = (capture[k] for k in ("start_ns", "end_ns"))
    # LEFT JOIN keeps identities with no scheduled slices; those are reported
    # unavailable rather than interpreted as a verified 0% CPU load.
    return f"""SELECT t.tid AS tid, t.name AS name, p.upid AS upid, t.utid AS utid,
  s.ts AS ts, s.dur AS dur, s.cpu AS cpu, p.name AS process,
  (SELECT COUNT(*) FROM stats
   WHERE value != 0 AND (severity IN ('data_loss','error')
   OR name IN ('traced_buf_chunks_overwritten','traced_buf_chunks_discarded',
               'ftrace_cpu_overrun_end'))) AS trace_loss
FROM thread t JOIN process p ON p.upid=t.upid
LEFT JOIN sched s ON s.utid=t.utid AND s.ts < {end}
                 AND (s.dur < 0 OR s.ts + s.dur > {start})
WHERE p.name={process} AND t.tid IN ({ids}) ORDER BY t.tid,s.ts;
"""


def summarize(csv_bytes, raw):
    capture, roles = _checked(raw)
    if not 0 < len(csv_bytes) <= TRACE_LIMIT:
        raise ValueError("Empty or oversized scheduler export")
    data = csv.DictReader(io.StringIO(csv_bytes.decode("utf-8"), newline=""))
    if tuple(data.fieldnames or ()) != COLUMNS:
        raise ValueError("Unexpected scheduler export columns")
    by_tid = {role["tid"]: (key, role["name"]) for key, role in roles.items()}
    result = {key: {"count": 0, "sum_ns": 0, "cpus": set(),
                    "end_ns": 0, "utid": None} for key in roles}
    process_ids = set()
    start, end = (capture[k] for k in ("start_ns", "end_ns"))
    hashes = {"trace_sha256": capture["trace_sha256"],
              "scheduler_csv_sha256": sha256(csv_bytes).hexdigest()}
    for row in data:
        if (set(row) != set(COLUMNS) or row["process"] != capture["package"]
                or _number(row["trace_loss"], "trace-loss rows", zero=True)):
            raise ValueError("Unrelated, malformed or lossy scheduler export")
        tid = _number(row["tid"], "thread id")
        if tid not in by_tid or row["name"] != by_tid[tid][1]:
            raise ValueError("Export does not match exact thread identity")
        role = result[by_tid[tid][0]]
        process_ids.add(_number(row["upid"], "process instance"))
        utid = _number(row["utid"], "thread instance")
        if role["utid"] not in (None, utid):
            raise ValueError("Thread id was reused during the recording")
        role["utid"] = utid
        if row["ts"] == row["dur"] == row["cpu"] == "":
            continue
        ts = _number(row["ts"], "scheduled start", zero=True)
        duration = _number(row["dur"], "complete scheduled duration")
        cpu = _number(row["cpu"], "CPU id", zero=True)
        left, right = max(ts, start), min(ts + duration, end)
        if right <= left or left < role["end_ns"]:
            raise ValueError("Scheduler evidence has overlapping or out-of-window slices")
        role["count"] += 1
        role["sum_ns"] += right - left
        role["end_ns"] = right
        role["cpus"].add(cpu)
    if len(process_ids) != 1 or result["ui"]["utid"] == result["raster"]["utid"]:
        raise ValueError("Expected separate role threads in one captured process instance")
    receipt = {}
    for key, role in result.items():
        receipt[key] = {
            "scheduled_cpu_ms": role["sum_ns"] / 1e6 if role["count"] else None,
            "percent_one_core_in_window": 100 * role["sum_ns"] / (end-start)
            if role["count"] else None,
            "sched_slice_count": role["count"], "distinct_cpus": len(role["cpus"]),
        }
    return dict(protocol="tradelab-motion-thread-cpu-v1", **hashes,
                window_duration_ms=(end-start)/1e6, package=capture["package"],
                device_and_workload=capture["settings"], threads=receipt,
                touch_to_present_ms=None,
                scope="exact process and thread schedule slices, no frame causality claim")


def run(processor, trace, settings, output):
    capture, _ = _checked(settings)
    if output.exists() or output.is_symlink() or _file_sha(trace) != capture["trace_sha256"]:
        raise ValueError("Trace fingerprint mismatch or pre-existing output")
    if not 0 < trace.stat().st_size <= RAW_TRACE_LIMIT:
        raise ValueError("Oversized scheduler trace")
    output.mkdir(mode=0o700)
    sql = output / "scheduler.sql"
    sql.write_text(query(settings), encoding="UTF-8")
    with (output / "scheduler.csv").open("xb") as handle:
        subprocess.run([str(processor.resolve(strict=True)), "query", "--format", "csv",
                        "-f", str(sql.resolve()), str(trace.resolve(strict=True))], stdout=handle,
                       check=True, timeout=90)
    if _file_sha(trace) != capture["trace_sha256"]:
        raise ValueError("Original trace changed during export")
    with (output / "scheduler.csv").open("rb") as handle:
        result = summarize(handle.read(TRACE_LIMIT + 1), settings)
    with (output / "receipt.json").open("x", encoding="UTF-8") as handle:
        json.dump(result, handle, sort_keys=True, indent=2, allow_nan=False)
    return result


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    for key in ("trace-processor", "trace", "settings", "new-output"):
        cli.add_argument("--"+key, type=Path, required=True)
    args = cli.parse_args()
    with args.settings.open("rb") as handle:
        raw = handle.read(16_385)
    if len(raw) > 16_384:
        raise ValueError("Oversized settings")
    print(json.dumps(run(args.trace_processor, args.trace, json.loads(raw), args.new_output)))


if __name__ == "__main__":
    main()
