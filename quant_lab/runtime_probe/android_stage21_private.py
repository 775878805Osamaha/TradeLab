"""Prepare and verify local-only, summary-mode Native CLI parity decks (no APK)."""
from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import stat
import subprocess
import tempfile

from .android_stage12_bundle import digest, local_sources
from .contract import MAX_MESSAGE, encode, execute, validate

DECK_VERSION = 1
MAX_CASES = 6
MAX_DECK_BYTES = 48 * 1024 * 1024
PIN = re.compile(r"[0-9a-f]{64}")
ROOT = Path(__file__).resolve().parents[1]
FIELDS = ("version", "ok", "output_sha256", "source_sha256", "cursor")
CONFIDENTIAL = "private local USB only; synthetic or owner-approved contract-compatible input; no APK"


def engine_pin(root: Path = ROOT) -> str:
    h = hashlib.sha256()
    for name in local_sources(root):
        h.update(name.encode("ascii") + b"\x00" + bytes.fromhex(digest(root / name)))
    return h.hexdigest()


def _local_read(path: Path, cap: int) -> bytes:
    with os.fdopen(os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK), "rb") as source:
        info = os.fstat(source.fileno())
        if not stat.S_ISREG(info.st_mode) or info.st_nlink != 1 or not 0 < info.st_size <= cap:
            raise ValueError("expected a bounded regular, unlinked private input file")
        result = source.read(cap + 1)
        if len(result) != info.st_size:
            raise ValueError("private input changed during reading")
        return result


def projection(result: dict) -> dict:
    if (not isinstance(result, dict) or type(result.get("version")) is not int or
            result.get("ok") is not True or set(result) - (set(FIELDS) | {"timing"}) or
            not all(isinstance(result.get(k), str) and PIN.fullmatch(result[k])
                    for k in ("source_sha256", "output_sha256")) or not isinstance(result.get("cursor"), dict)):
        raise ValueError("Native CLI produced no valid summary projection")
    return {key: result[key] for key in FIELDS}


def prepare(paths: list[Path], dest: Path, *, root: Path = ROOT) -> dict:
    if not 1 <= len(paths) <= MAX_CASES or dest.exists() or dest.is_symlink():
        raise ValueError("choose one to six local frames and a new deck directory")
    rows, total = [], 0
    with tempfile.TemporaryDirectory(dir=dest.parent, prefix=".android21-deck-") as temporary:
        work = Path(temporary) / "private"
        work.mkdir(mode=0o700)
        for index, path in enumerate(paths, 1):
            raw = _local_read(path, MAX_MESSAGE)
            raw_value = json.loads(raw)
            if not isinstance(raw_value, dict) or raw_value.get("response") != "summary":
                raise ValueError(f"private case {index} must be summary mode; no raw event export")
            validate(raw_value)
            frame = encode(raw_value)
            total += len(frame)
            if len(frame) > MAX_MESSAGE or total > MAX_DECK_BYTES:
                raise ValueError("private deck exceeds existing native message or local staging budget")
            name = f"case-{index}.json"
            result = projection(execute(raw_value))
            (work / name).write_bytes(frame)
            (work / name).chmod(0o600)
            rows.append({"file": name, "bytes": len(frame), "sha256": hashlib.sha256(frame).hexdigest(),
                         "linux_expected": result})
        manifest = {"version": DECK_VERSION, "scope": CONFIDENTIAL, "engine_sha256": engine_pin(root),
                    "cases": rows}
        (work / "private-receipt.json").write_bytes(encode(manifest))
        (work / "private-receipt.json").chmod(0o600)
        if dest.exists() or dest.is_symlink():
            raise ValueError("private deck destination already exists")
        work.rename(dest)
    return {**manifest, "private_deck_receipt_sha256": digest(dest / "private-receipt.json")}


def verify(deck: Path, pin: str, *, root: Path = ROOT) -> dict:
    if not PIN.fullmatch(pin) or deck.is_symlink() or not deck.is_dir():
        raise ValueError("independently pinned private deck required")
    raw = _local_read(deck / "private-receipt.json", 65_536)
    if hashlib.sha256(raw).hexdigest() != pin:
        raise ValueError("private deck manifest changed")
    record = json.loads(raw)
    if (set(record) != {"version", "scope", "engine_sha256", "cases"} or
            type(record["version"]) is not int or record["version"] != DECK_VERSION or
            record["scope"] != CONFIDENTIAL or record["engine_sha256"] != engine_pin(root) or
            not isinstance(record["cases"], list) or not 1 <= len(record["cases"]) <= MAX_CASES):
        raise ValueError("private deck version, scope, runtime or case count mismatch")
    names = {f"case-{index}.json" for index in range(1, len(record["cases"]) + 1)}
    if {p.name for p in deck.iterdir()} != names | {"private-receipt.json"}:
        raise ValueError("unexpected private deck files")
    total = 0
    for index, row in enumerate(record["cases"], 1):
        if (not isinstance(row, dict) or set(row) != {"file", "bytes", "sha256", "linux_expected"} or
                row["file"] != f"case-{index}.json" or type(row["bytes"]) is not int):
            raise ValueError("unexpected private deck item")
        data = _local_read(deck / row["file"], MAX_MESSAGE)
        total += len(data)
        if (len(data) != row["bytes"] or hashlib.sha256(data).hexdigest() != row["sha256"] or
                total > MAX_DECK_BYTES):
            raise ValueError("private deck payload changed or exceeded budget")
        projection(row["linux_expected"])
        value = json.loads(data)
        if not isinstance(value, dict) or value.get("response") != "summary":
            raise ValueError("private deck result must not expose raw events")
    return record


def copy_inputs(deck: Path, pin: str, target: Path) -> dict:
    record = verify(deck, pin)
    target.mkdir(mode=0o700)
    for case in record["cases"]:
        name = case["file"]
        content = _local_read(deck / name, MAX_MESSAGE)
        if len(content) != case["bytes"] or hashlib.sha256(content).hexdigest() != case["sha256"]:
            raise ValueError("private frame changed while creating the device staging copy")
        fd = os.open(target / name, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
        with os.fdopen(fd, "wb") as writer:
            writer.write(content)
    return record


def assert_usb(adb: Path, serial: str) -> None:
    if any(os.environ.get(key) for key in (
        "ADB_SERVER_SOCKET", "ANDROID_ADB_SERVER_ADDRESS", "ANDROID_ADB_SERVER_PORT", "ADB_SERVER_PORT"
    )):
        raise ValueError("private payload requires a standard local ADB server")
    if not re.fullmatch(r"[A-Za-z0-9._-]+", serial) or serial.startswith(("-", "emulator-")):
        raise ValueError("private payload requires an explicitly authorized local USB serial")
    found = subprocess.run([str(adb), "-d", "get-serialno"], text=True, capture_output=True,
                           check=True, timeout=12).stdout.strip()
    if found != serial:
        raise ValueError("private payload requires the selected device to be USB-attached")


def compare(record: dict, guest: bytes) -> dict:
    if not 0 < len(guest) <= 64 * 1024:
        raise ValueError("private device output absent or exceeds bounded summary")
    results = guest.splitlines()
    expected = record["cases"]
    if len(results) != len(expected):
        raise ValueError("private device parity returned a partial or oversized result batch")
    rows = []
    for index, (line, case) in enumerate(zip(results, expected), 1):
        frame = json.loads(line)
        value = projection(frame)
        if value != case["linux_expected"]:
            raise ValueError(f"private device parity frame {index} does not match Linux")
        timing = frame.get("timing")
        fields = ("compile_ns", "execution_ns", "step_p50_ns", "step_p95_ns", "step_p99_ns")
        if (not isinstance(timing, dict) or set(timing) != set(fields) or
                any(type(timing[k]) is not int or not 0 <= timing[k] < 1 << 63 for k in fields) or
                not timing["step_p50_ns"] <= timing["step_p95_ns"] <= timing["step_p99_ns"]):
            raise ValueError("missing or malformed device runtime timing summary")
        rows.append({"case_index": index, "projection": value, "device_timing": timing})
    return {"matching_cases": len(rows), "cases": rows, "scope": CONFIDENTIAL}


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="action", required=True)
    one = commands.add_parser("prepare")
    one.add_argument("--out", type=Path, required=True)
    one.add_argument("frames", type=Path, nargs="+")
    two = commands.add_parser("verify")
    two.add_argument("--deck", type=Path, required=True)
    two.add_argument("--pin", required=True)
    copy = commands.add_parser("device-copy")
    copy.add_argument("--deck", type=Path, required=True)
    copy.add_argument("--pin", required=True)
    copy.add_argument("--out", type=Path, required=True)
    three = commands.add_parser("usb")
    three.add_argument("--adb", type=Path, required=True)
    three.add_argument("--serial", required=True)
    args = parser.parse_args()
    if args.action == "prepare":
        record = prepare(args.frames, args.out)
        print(json.dumps({"private_deck_receipt_sha256": record["private_deck_receipt_sha256"],
                          "cases": len(record["cases"]), "scope": CONFIDENTIAL}))
    elif args.action == "verify":
        record = verify(args.deck, args.pin)
        print(json.dumps({"verified_cases": len(record["cases"]), "scope": CONFIDENTIAL}))
    elif args.action == "device-copy":
        items = copy_inputs(args.deck, args.pin, args.out)["cases"]
        for item in items:
            print(f"{item['sha256']}  {item['file']}")
    else:
        assert_usb(args.adb, args.serial)


if __name__ == "__main__":
    main()
