"""Check the owner-supplied ARM64 synthetic receipt against a pinned Linux witness.

A consistency check, not a device attestation. Reads the two small summaries,
not checkout data, an index, or the owner's original fixtures.
"""
import argparse
from hashlib import sha256
import json
import math
from pathlib import Path
import re

MAX_BYTES = 16 * 1024


def load(path):
    if path.is_symlink() or not path.is_file() or not 0 < path.stat().st_size <= MAX_BYTES:
        raise ValueError("expected a bounded regular receipt")
    with path.open("rb") as f:
        raw = f.read(MAX_BYTES + 1)
    if not 0 < len(raw) <= MAX_BYTES:
        raise ValueError("receipt changed during reading")
    return json.loads(raw), sha256(raw).hexdigest()


def _number(value):
    return type(value) in (int, float) and 0 < value < 10**12


def verify(android_path, linux_path, linux_sha):
    host, host_pin = load(linux_path)
    device, device_pin = load(android_path)
    if not re.fullmatch("[0-9a-f]{64}", linux_sha) or linux_sha != host_pin:
        raise ValueError("independent Linux receipt SHA-256 mismatch")
    if host["platform"]["execution"] != "linux_host_smoke_not_android":
        raise ValueError("wrong Linux reference scope")
    platform = device["platform"]
    if (set(platform) != {"execution", "machine", "android_api", "abi", "page_bytes"}
            or platform["execution"] != "termux_arm64_device"
            or platform["machine"] != "aarch64" or platform["abi"] != "arm64-v8a"
            or platform["page_bytes"] not in (4096, 16384)
            or type(platform["android_api"]) is not int or not 24 <= platform["android_api"] <= 1000):
        raise ValueError("not an ARM64 Termux device receipt")
    equal = ("receipt_version", "scope", "manifest_sha256", "source_files_verified",
             "decoder_source_sha256", "differential_tests_passed")
    if (set(device) != set(host) or any(device[key] != host[key] for key in equal)
            or not all(re.fullmatch("[0-9a-f]{64}", device[key]) for key in
                       ("manifest_sha256", "decoder_source_sha256"))
            or not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", device["python_version"])):
        raise ValueError("receipt must match the reviewed source and declared gate")
    if not all(_number(device[key]) for key in ("compile_import_ms", "overall_wall_ms",
                                                "in_process_cpu_ms_excluding_compiler", "peak_process_rss_kib")):
        raise ValueError("invalid bounded measurement")
    s = device["authenticated_store"]
    h = host["authenticated_store"]
    if set(s) != set(h) or any(s[key] != h[key] for key in
                ("authenticated_native_restores", "authenticated_python_restores",
                 "authenticated_native_graph_tape_restores",
                 "graph_projection_sha256", "copied_delta_bytes")):
        raise ValueError("authenticated projection differs")
    if any(s[key] is not True for key in ("bad_mac_rejected_before_c", "pre_cancelled_rejected_before_c",
                                          "shared_token_did_not_unify_runtime_objects")):
        raise ValueError("required authentication and cancellation outcomes absent")
    batches, med = s["mean_within_batch_ms"], s["median_batch_mean_ms"]
    if set(batches) != {"python", "native"} or set(batches) != set(med):
        raise ValueError("invalid ABBA measurements")
    for label, values in batches.items():
        if not (len(values) == 6 and all(_number(x) for x in values) and _number(med[label])):
            raise ValueError("invalid ABBA measurement")
        ranked = sorted(values)
        if not math.isclose(med[label], (ranked[2] + ranked[3]) / 2, rel_tol=1e-9):
            raise ValueError("inconsistent median")
    return {
        "status": "owner_receipt_matches_linux_synthetic_witness_not_device_attestation",
        "owner_receipt_sha256": device_pin, "linux_receipt_sha256": host_pin,
        "device": platform, "graph_projection_sha256": s["graph_projection_sha256"],
        "native_restores": s["authenticated_native_restores"],
        "native_graph_tape_restores": s["authenticated_native_graph_tape_restores"],
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("android_receipt", type=Path)
    parser.add_argument("linux_receipt", type=Path)
    parser.add_argument("--linux-sha256", required=True)
    args = parser.parse_args()
    print(json.dumps(verify(args.android_receipt, args.linux_receipt, args.linux_sha256), indent=2))


if __name__ == "__main__":
    main()
