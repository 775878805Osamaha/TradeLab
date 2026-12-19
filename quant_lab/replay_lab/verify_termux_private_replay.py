"""Compare owner-supplied private Termux build/seek receipts, not device attestation."""
import argparse
from hashlib import sha256
import json
import math
from pathlib import Path
import re

from termux_private_replay import ACTIONS, COLD_TARGET, EXPECTED, LIMIT_BYTES, LIMIT_PACKS, LIMIT_PACK_BYTES, ROWS, SEEK_DIGEST


def _load(path):
    if path.is_symlink() or not path.is_file() or not 0 < path.stat().st_size <= 64 << 10:
        raise ValueError("expected one small regular summary receipt")
    with path.open("rb") as f:
        raw = f.read((64 << 10) + 1)
    if len(raw) > 64 << 10:
        raise ValueError("oversized receipt")
    return json.loads(raw), sha256(raw).hexdigest()


def _verify_instrumented(detail):
    if type(detail) is not dict:
        raise ValueError("invalid instrumented clocks")
    keys = ("wall_ns", "thread_cpu_ns", "off_cpu_ns", "unassigned_wall_ns")
    if any(type(detail.get(k)) is not int or detail[k] < 0 for k in keys):
        raise ValueError("invalid instrumented clocks")
    waiting = detail.get("scheduler_runqueue_ns")
    if waiting is not None and (type(waiting) is not int or waiting < 0):
        raise ValueError("invalid scheduler counter")
    if detail["off_cpu_ns"] != max(0, detail["wall_ns"] - detail["thread_cpu_ns"]):
        raise ValueError("inconsistent off-CPU time")
    phases = detail.get("phases")
    allowed = {"authenticated_read_and_decode", "binary_decode", "graph_reconstruction",
               "native_graph_binding", "apply_runtime_state", "execution_and_runtime_output",
               "final_frame_copy", "gc_gen_0", "gc_gen_1", "gc_gen_2"}
    if type(phases) is not dict or set(phases) - allowed:
        raise ValueError("invalid exclusive phases")
    for phase in phases.values():
        if (type(phase) is not dict or set(phase) != {"wall_ns", "thread_cpu_ns", "calls"}
                or any(type(v) is not int or v < 0 for v in phase.values()) or phase["calls"] == 0):
            raise ValueError("invalid exclusive phase counters")
    if sum(p["wall_ns"] for p in phases.values()) + detail["unassigned_wall_ns"] != detail["wall_ns"]:
        raise ValueError("inconsistent exclusive phase wall time")


def verify(build, seek, manifest, tree, *, linux=False, require_native_graph=False, require_quiet_intermediate=False, cold=None):
    if not re.fullmatch(r"[0-9a-f]{64}", manifest) or not re.fullmatch(r"[0-9a-f]{40}", tree):
        raise ValueError("expected pinned manifest and source tree")
    a, build_sha = _load(build)
    b, seek_sha = _load(seek)
    cold_row, cold_sha = (None, None) if cold is None else _load(cold)
    cases = [("build", a), ("seek", b)]
    if cold is not None:
        cases.append(("cold", cold_row))
    for case, row in cases:
        platform = row["platform"]
        if row["case"] != case or row["schema"] != 1 or row["deck_manifest_sha256"] != manifest or row["git_tree"] != tree:
            raise ValueError("distinct case receipts from the pinned deck required")
        if linux:
            if platform["execution"] != "linux_host_smoke_not_android":
                raise ValueError("expected a Linux reference witness")
        elif (platform["execution"] != "termux_arm64_device" or platform["machine"] != "aarch64"
              or platform["abi"] != "arm64-v8a" or type(platform["android_api"]) is not int
              or platform["android_api"] < 24 or platform["page_bytes"] not in (4096, 16384)):
            raise ValueError("expected ARM64 Termux, not a Linux reference witness")
        if any(type(row[k]) not in (float, int) or not math.isfinite(row[k]) or row[k] <= 0
               for k in ("wall_seconds", "cpu_seconds", "peak_rss_kib")):
            raise ValueError("invalid receipt metrics")
    if any(row["platform"] != a["platform"] for _, row in cases):
        raise ValueError("build and seek report different environments")
    x, y = a["result"], b["result"]
    if (
        (x["retained_anchors"], x["bars"], x["closed"], x["fills"], x["rejections"], x["evictions"],
         x["budget_bytes"], x["pack_budget"], x["max_pack_bytes"])
        != (len(EXPECTED), ROWS, 238, 461, 0, 0, LIMIT_BYTES, LIMIT_PACKS, LIMIT_PACK_BYTES)
        or type(x["exact_disk_bytes"]) is not int or not 0 < x["exact_disk_bytes"] <= LIMIT_BYTES
    ):
        raise ValueError("full checkpoint coverage or budget differs")
    if (
        (y["actions"], y["matched"], y["output_sha256"], y["index_anchors"])
        != (ACTIONS, ACTIONS, SEEK_DIGEST, len(EXPECTED))
        or type(y["plain_c_decoder_calls"]) is not int or not 0 < y["plain_c_decoder_calls"] <= ACTIONS
    ):
        raise ValueError("full plain C replay parity differs")
    quiet_build = x.get("intermediate_output_omitted", False)
    quiet_seek = y.get("intermediate_output_omitted", False)
    if (type(quiet_build) is not bool or type(quiet_seek) is not bool
            or (require_quiet_intermediate and not (quiet_build and quiet_seek))):
        raise ValueError("expected qualified quiet build and seek modes")
    if quiet_build != quiet_seek:
        raise ValueError("build and seek report different intermediate output modes")
    graph_calls = y.get("native_graph_bind_calls", 0)
    graph_backend = y.get("graph_binding", "reference_python")
    if (type(graph_calls) is not int or
            (graph_backend == "reference_python" and graph_calls != 0) or
            (graph_backend == "opt_in_c" and graph_calls != y["plain_c_decoder_calls"]) or
            graph_backend not in ("reference_python", "opt_in_c") or
            (require_native_graph and (graph_backend != "opt_in_c" or graph_calls != 3602))):
        raise ValueError("unexpected graph binding coverage")
    if any(type(y[k]) not in (float, int) or not math.isfinite(y[k]) or y[k] < 0
           for k in ("max_seconds", "wall_seconds", "cpu_seconds", "peak_rss_kib")):
        raise ValueError("invalid replay metrics")
    # Match the released benchmark definition: arbitrary, non-anchor
    # indexed seeks. Overall latency is also disclosed, but cannot pass
    # the arbitrary group on the strength of exact anchors or active frames.
    def latency(group, count):
        if type(group) is not dict or type(group.get("actions")) is not int or group["actions"] != count:
            raise ValueError("unexpected latency group")
        points = tuple(group.get(k) for k in ("median_ms", "p95_ms", "p99_ms"))
        if any(type(t) not in (int,float) or not math.isfinite(t) or t <= 0 for t in points):
            raise ValueError("missing or invalid percentile")
        if not points[0] <= points[1] <= points[2] <= y["max_seconds"] * 1000:
            raise ValueError("inconsistent percentiles")
        return points

    overall = latency(y.get("latency"), ACTIONS)
    groups = y.get("groups")
    if type(groups) is not dict:
        raise ValueError("arbitrary seek metrics missing")
    arbitrary_group = groups.get("arbitrary_indexed")
    arbitrary = latency(arbitrary_group, 3364)
    arbitrary_max = arbitrary_group.get("max_seconds")
    if (type(arbitrary_max) not in (int,float) or not math.isfinite(arbitrary_max) or
            not arbitrary[2] <= arbitrary_max*1000 <= y["max_seconds"]*1000):
        raise ValueError("inconsistent maximum indexed seek")
    profiled = y.get("profiled_tail", False)
    if type(profiled) is not bool:
        raise ValueError("invalid instrumentation flag")
    tail = y.get("tail")
    slow_count = None
    if tail is not None:
        if type(tail) is not dict or type(tail.get("at_least_one_second")) is not int:
            raise ValueError("invalid slow transition count")
        slow_count = tail["at_least_one_second"]
        top = tail.get("top")
        if not 0 <= slow_count <= ACTIONS or (slow_count == 0) != (y["max_seconds"] < 1):
            raise ValueError("inconsistent slow transition count")
        if type(top) is not list or len(top) != 16:
            raise ValueError("missing bounded tail detail")
        times, ordinals = [], set()
        for row in top:
            if type(row) is not dict:
                raise ValueError("invalid slow transition row")
            ordinal, duration = row.get("ordinal"), row.get("wall_seconds")
            if (type(ordinal) is not int or not 1 <= ordinal <= ACTIONS or ordinal in ordinals
                    or type(duration) not in (int, float) or not math.isfinite(duration) or duration < 0
                    or ("instrumented" in row) != profiled):
                raise ValueError("invalid slow transition row")
            if profiled:
                _verify_instrumented(row["instrumented"])
            times.append(duration)
            ordinals.add(ordinal)
        if (times != sorted(times, reverse=True) or times[0] != y["max_seconds"]
                or sum(t >= 1 for t in times) != min(16, slow_count)):
            raise ValueError("inconsistent slow transition detail")
    elif profiled:
        raise ValueError("profiled receipt lacks tail detail")
    numerically_passed = arbitrary[2] < 500 and y["max_seconds"] < 1
    # A faster experimental route, old summary, or diagnostic trace can still
    # attest parity in its own scope; none qualifies the normal Android route.
    excluded = [reason for active, reason in (
        (linux, "linux_reference"),
        (profiled, "diagnostic_instrumentation"),
        (quiet_seek, "experimental_quiet_intermediate"),
        (slow_count is None, "missing_slow_transition_count"),
    ) if active]
    latency_summary = dict(arbitrary_indexed_actions=3364,
                    arbitrary_p50_ms=arbitrary[0], arbitrary_p95_ms=arbitrary[1],
                    arbitrary_p99_ms=arbitrary[2], arbitrary_max_seconds=arbitrary_max,
                    overall_p50_ms=overall[0],overall_p95_ms=overall[1],
                    overall_p99_ms=overall[2],overall_max_seconds=y["max_seconds"],
                    no_transition_at_least_one_second=y["max_seconds"]<1,
                    transitions_at_least_one_second=slow_count,
                    profiled_tail=profiled, numeric_targets_met=numerically_passed,
                    performance_gate_exclusions=excluded,
                    physical_android_performance_gate_passed=(None if excluded else numerically_passed))
    cold_summary = None
    if cold_row is not None:
        c = cold_row["result"]
        clocks = ("engine_and_seek_wall_seconds", "engine_and_seek_cpu_seconds")
        if (type(c) is not dict or set(c) != {*clocks, "target", "processed_bars",
                "disk_index", "memory_checkpoints", "oracle_match"}
                or any(type(c[k]) is not int for k in ("target", "processed_bars", "memory_checkpoints"))
                or (c["target"], c["processed_bars"], c["memory_checkpoints"]) != (COLD_TARGET, COLD_TARGET, 0)
                or c["disk_index"] is not False or c["oracle_match"] is not True
                or any(type(c[k]) not in (int, float) or not math.isfinite(c[k]) or c[k] <= 0 for k in clocks)
                or c[clocks[0]] > cold_row["wall_seconds"] or c[clocks[1]] > cold_row["cpu_seconds"]):
            raise ValueError("invalid verified cold seek")
        cold_summary = {**c, "receipt_sha256": cold_sha,
                        "numeric_target_met": c[clocks[0]] < 10}
    joint_gate = (None if excluded or cold_summary is None
                  else numerically_passed and cold_summary["numeric_target_met"])
    return {"status": "linux_reference_verified" if linux else "owner_receipts_consistent_not_attestation",
            "build_receipt_sha256": build_sha, "seek_receipt_sha256": seek_sha,
            "actions_matched": ACTIONS, "anchors": len(EXPECTED), "plain_c_calls": y["plain_c_decoder_calls"],
            "seek_projection_sha256": SEEK_DIGEST, "platform": a["platform"],
            "parity_passed": True, "latency": latency_summary,
            "cold": cold_summary, "original_arm64_latency_targets_met": joint_gate,
            "graph_binding": graph_backend, "native_graph_bind_calls": graph_calls,
            "quiet_intermediate": {"build": quiet_build, "seek": quiet_seek}}


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("build_receipt", type=Path)
    p.add_argument("seek_receipt", type=Path)
    p.add_argument("--manifest-sha256", required=True)
    p.add_argument("--tree", required=True)
    p.add_argument("--cold-receipt", type=Path)
    p.add_argument("--linux-reference", action="store_true")
    p.add_argument("--require-native-graph", action="store_true")
    p.add_argument("--require-quiet-intermediate", action="store_true")
    a = p.parse_args()
    print(json.dumps(verify(a.build_receipt, a.seek_receipt, a.manifest_sha256, a.tree, linux=a.linux_reference,
                            require_native_graph=a.require_native_graph,
                            require_quiet_intermediate=a.require_quiet_intermediate, cold=a.cold_receipt),
                     indent=2, sort_keys=True))


if __name__ == "__main__":
    main()
