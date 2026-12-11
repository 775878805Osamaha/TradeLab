"""Compare owner-supplied private Termux build/seek receipts, not device attestation."""
import argparse
from hashlib import sha256
import json
import math
from pathlib import Path
import re

from termux_private_replay import ACTIONS, EXPECTED, LIMIT_BYTES, LIMIT_PACKS, LIMIT_PACK_BYTES, ROWS, SEEK_DIGEST


def _load(path):
    if path.is_symlink() or not path.is_file() or not 0 < path.stat().st_size <= 64 << 10:
        raise ValueError("expected one small regular summary receipt")
    with path.open("rb") as f:
        raw = f.read((64 << 10) + 1)
    if len(raw) > 64 << 10:
        raise ValueError("oversized receipt")
    return json.loads(raw), sha256(raw).hexdigest()


def verify(build, seek, manifest, tree, *, linux=False, require_native_graph=False):
    if not re.fullmatch(r"[0-9a-f]{64}", manifest) or not re.fullmatch(r"[0-9a-f]{40}", tree):
        raise ValueError("expected pinned manifest and source tree")
    a, build_sha = _load(build)
    b, seek_sha = _load(seek)
    for case, row in (("build", a), ("seek", b)):
        platform = row["platform"]
        if row["case"] != case or row["schema"] != 1 or row["deck_manifest_sha256"] != manifest or row["git_tree"] != tree:
            raise ValueError("distinct build/seek receipts from the pinned deck required")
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
    if a["platform"] != b["platform"]:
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
    numerically_passed = arbitrary[2] < 500 and y["max_seconds"] < 1
    latency_summary = dict(arbitrary_indexed_actions=3364,
                    arbitrary_p50_ms=arbitrary[0], arbitrary_p95_ms=arbitrary[1],
                    arbitrary_p99_ms=arbitrary[2], arbitrary_max_seconds=arbitrary_max,
                    overall_p50_ms=overall[0],overall_p95_ms=overall[1],
                    overall_p99_ms=overall[2],overall_max_seconds=y["max_seconds"],
                    no_transition_at_least_one_second=y["max_seconds"]<1,
                    numeric_targets_met=numerically_passed,
                    physical_android_performance_gate_passed=(None if linux else numerically_passed))
    return {"status": "linux_reference_verified" if linux else "owner_receipts_consistent_not_attestation",
            "build_receipt_sha256": build_sha, "seek_receipt_sha256": seek_sha,
            "actions_matched": ACTIONS, "anchors": len(EXPECTED), "plain_c_calls": y["plain_c_decoder_calls"],
            "seek_projection_sha256": SEEK_DIGEST, "platform": a["platform"],
            "parity_passed": True, "latency": latency_summary,
            "graph_binding": graph_backend, "native_graph_bind_calls": graph_calls}


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("build_receipt", type=Path)
    p.add_argument("seek_receipt", type=Path)
    p.add_argument("--manifest-sha256", required=True)
    p.add_argument("--tree", required=True)
    p.add_argument("--linux-reference", action="store_true")
    p.add_argument("--require-native-graph", action="store_true")
    a = p.parse_args()
    print(json.dumps(verify(a.build_receipt, a.seek_receipt, a.manifest_sha256, a.tree, linux=a.linux_reference,
                            require_native_graph=a.require_native_graph),
                     indent=2, sort_keys=True))


if __name__ == "__main__":
    main()
