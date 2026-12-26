"""Verify a Stage 33 build-only receipt against the issued engine package."""
import argparse
import hashlib
import json
import math
from pathlib import Path
import re

from termux_direct_capture import BASE, CANONICAL, CANONICAL_BYTES, INDEX_BYTES

METRICS = {"causal_advance_wall_seconds", "causal_advance_cpu_seconds",
           "capture_wall_seconds", "capture_cpu_seconds", "pack_write_wall_seconds",
           "pack_write_cpu_seconds"}


def unique(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError("duplicate key in result")
        result[key] = value
    return result


def finite(value):
    return type(value) in (int, float) and math.isfinite(value) and value > 0


def verify(row, manifest_pin, code_tree, *, linux=False):
    if (not re.fullmatch("[0-9a-f]{64}", manifest_pin)
            or not re.fullmatch("[0-9a-f]{40}", code_tree)):
        raise ValueError("a separate valid package manifest pin and tree are required")
    if (row.get("schema") != 1 or row.get("source_base") != BASE
            or row.get("engine_manifest_sha256") != manifest_pin or row.get("git_tree") != code_tree
            or row.get("scope") != "native direct capture build only; no seeks and no Flutter"):
        raise ValueError("build receipt provenance mismatch")
    platform = row["platform"]
    if linux:
        if platform.get("execution") != "linux_host_smoke_not_android":
            raise ValueError("not the Linux host reference")
    elif (platform.get("execution") != "termux_arm64_device" or platform.get("machine") != "aarch64"
          or platform.get("android_api") != 33 or "arm64-v8a" not in platform.get("abi", [])
          or platform.get("page_bytes") not in (4096, 16384)):
        raise ValueError("not an Android 13 ARM64 Termux build receipt")
    version = row["python"]
    if (type(version) is not list or len(version) != 3 or version[0] != 3
            or any(type(x) is not int or not 0 <= x <= 99 for x in version)):
        raise ValueError("invalid CPython version")
    result = row["result"]
    for key, value in {
        "authenticated_records": 638, "retained_anchors": 638, "bars": 11481, "closed": 238, "fills": 461,
        "exact_disk_bytes": INDEX_BYTES, "canonical_raw_bytes": CANONICAL_BYTES, "budget_bytes": 64 << 20,
        "pack_budget": 24, "max_pack_bytes": 8 << 20, "ordered_checkpoint_sha256": CANONICAL,
    }.items():
        if result.get(key) != value or type(result.get(key)) is not type(value):
            raise ValueError("canonical build counter or digest mismatch: " + key)
    if row.get("capture_calls") != 638:
        raise ValueError("expected direct C capture for every checkpoint")
    phases = result["build_phases"]
    if set(phases) != METRICS or not all(map(finite, phases.values())):
        raise ValueError("missing or invalid measured build stages")
    for key in ("wall_seconds", "cpu_seconds", "peak_rss_kib", "audit_wall_seconds", "audit_cpu_seconds"):
        if not finite(result.get(key)):
            raise ValueError("invalid or missing build metric: " + key)
    for clock in ("wall", "cpu"):
        total = row.get(f"{clock}_with_audit_seconds")
        if not finite(total) or total < result[f"{clock}_seconds"] + result[f"audit_{clock}_seconds"]:
            raise ValueError("inconsistent total build/audit time")
    return {"platform": platform, "python": version, "canonical_checkpoints": 638,
            "build_wall_seconds": result["wall_seconds"], "audit_wall_seconds": result["audit_wall_seconds"],
            "build_cpu_seconds": result["cpu_seconds"], "peak_rss_kib": result["peak_rss_kib"],
            "ordered_checkpoint_sha256": CANONICAL, "seeks_executed": False,
            "flutter_tested": False}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("receipt", type=Path)
    parser.add_argument("--pin", required=True)
    parser.add_argument("--tree", required=True)
    parser.add_argument("--linux", action="store_true")
    args = parser.parse_args()
    if (not args.receipt.is_file() or args.receipt.is_symlink()
            or not 0 < args.receipt.stat().st_size <= 16 << 10):
        parser.error("expected the small summary receipt only")
    raw = args.receipt.read_bytes()
    parsed = json.loads(raw, object_pairs_hook=unique)
    verdict = verify(parsed, args.pin, args.tree, linux=args.linux)
    print(json.dumps(verdict | {"receipt_sha256": hashlib.sha256(raw).hexdigest()}, sort_keys=True))


if __name__ == "__main__":
    main()
