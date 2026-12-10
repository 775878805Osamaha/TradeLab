"""Check the shape and pinned hashes of an owner-supplied ARM64 direct receipt.

This is a provenance consistency check, not remote attestation. No device IDs,
paths or other unexpected fields are emitted, even if the input is malformed.
"""
from __future__ import annotations

import argparse
import json
import math
from pathlib import Path


MAX_RECEIPT = 8192
PINNED_VALUES = {
    "receipt_version": 1,
    "scope": "Android ARM64 synthetic Native CLI only; Termux private app process; no APK, ADB, Flutter, or device UI",
    "transport": "termux_private_direct",
    "status": "passed",
    "android_abi": "arm64-v8a",
    "kernel_machine": "aarch64",
    "package_receipt_sha256": "0c65a339819d53e91711688916bff825e2fece3d180bd22b7dee47775bed8b2d",
    "verified_local_payload_files": 906,
    "verified_probe_manifest_files": 41,
    "native_cli_sha256": "aaeb2e698c50240ea66ef6a0381267da0659308e0e2fa808b074b3bb2d1c110b",
    "libpython_sha256": "03c7f943e761b966e46493d287c19e97a8b2b340d3acd627152b7cc8727eed95",
    "matched_linux_projection_sha256": "e49abbeb81b87642cdd610ea0bfa1772388c7324c6a19a5aac6c0bd28581b1db",
    "bionic_dynamic_link_and_cpython_initialized": True,
    "scratch_cleaned": True,
    "prestart_cancellations_passed": 3,
    "observed_inflight_cancellations_passed": 3,
}


def _unique(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError("RECEIPT_DUPLICATE_FIELD")
        result[key] = value
    return result


def verify(raw: bytes) -> dict:
    if not 0 < len(raw) <= MAX_RECEIPT:
        raise ValueError("RECEIPT_SIZE_INVALID")
    try:
        receipt = json.loads(raw, object_pairs_hook=_unique)
    except (ValueError, RecursionError):
        raise ValueError("RECEIPT_JSON_INVALID") from None
    if type(receipt) is not dict or receipt.keys() != (
        PINNED_VALUES.keys() | {"android_api", "page_size_bytes", "synthetic_trials"}
    ):
        raise ValueError("RECEIPT_FIELDS_INVALID")
    for key, expected in PINNED_VALUES.items():
        value = receipt[key]
        if type(value) is not type(expected) or value != expected:
            raise ValueError("RECEIPT_PIN_OR_RESULT_MISMATCH")
    api, page = receipt["android_api"], receipt["page_size_bytes"]
    if type(api) is not int or not 30 <= api <= 999 or type(page) is not int or page not in (4096, 16384):
        raise ValueError("RECEIPT_ANDROID_CONTEXT_INVALID")
    trials = receipt["synthetic_trials"]
    if type(trials) is not list or len(trials) != 3:
        raise ValueError("RECEIPT_TRIALS_INVALID")
    times = []
    for trial in trials:
        if (type(trial) is not dict or trial.keys() != {"matched_frames", "process_wall_seconds"}
                or type(trial["matched_frames"]) is not int or trial["matched_frames"] != 5):
            raise ValueError("RECEIPT_TRIALS_INVALID")
        wall = trial["process_wall_seconds"]
        if type(wall) not in (int, float) or not 0 < wall <= 120 or not math.isfinite(wall):
            raise ValueError("RECEIPT_TRIALS_INVALID")
        times.append(wall)
    return {"status": "consistent_owner_supplied_synthetic_receipt",
            "android_api": api, "page_size_bytes": page, "matching_trials": len(times),
            "matching_frames_per_trial": 5, "process_wall_seconds": times,
            "device_attested": False}


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("receipt", type=Path)
    args = parser.parse_args()
    try:
        with args.receipt.open("rb") as stream:
            result = verify(stream.read(MAX_RECEIPT + 1))
    except OSError:
        parser.exit(2, "RECEIPT_UNREADABLE\n")
    except ValueError as error:
        parser.exit(2, f"{error}\n")
    print(json.dumps(result, sort_keys=True))


if __name__ == "__main__":
    main()
