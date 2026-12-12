"""Drive the reviewed Android Native CLI over a single authorized wired ADB target."""
from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
from collections.abc import Callable
import re
import subprocess
import sys
import tempfile
import time

from .android_stage11_vectors import compare
from .android_stage12_bundle import digest, verify_bundle
from .android_stage16_verify import verify_staged
from .android_stage18_device import doctor
from .android_stage21_private import assert_usb, compare as private_compare, copy_inputs

ABI = "arm64-v8a"
REMOTE_PATH = re.compile(r"/data/local/tmp/tradelab-stage22\.[A-Za-z0-9]+")
SMOKE_ARGS = ("vectors/historical.json vectors/replay.json vectors/realtime.json -cancel "
              "-cancel-in-flight vectors/cancel_inflight.json vectors/compile_error.json vectors/recovery.json")
MAX_RESPONSE = 1 << 20
SPACE_RESERVE = 8 << 20


def _adb_prefix(adb):
    if isinstance(adb, tuple):
        return [os.fspath(word) for word in adb]
    return [os.fspath(adb)]


def _invoke(adb, *args, deadline):
    remaining = deadline - time.monotonic()
    if remaining <= 0:
        raise TimeoutError("ADB test time budget exhausted")
    result = subprocess.run([*_adb_prefix(adb), *args], stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                            timeout=remaining, check=False)
    if result.returncode:
        # ADB stderr can contain device identifiers and host paths; no public log.
        raise ValueError(f"ADB {args[0] if not args[0].startswith('-') else 'device'} operation failed "
                         f"(exit {result.returncode}); verify local authorization and storage")
    if len(result.stdout) > MAX_RESPONSE:
        raise ValueError("ADB response exceeded the bounded receipt limit")
    return result.stdout


def _free_bytes(output: bytes) -> int:
    # Android Toybox/toolbox can format the header differently. We only consume
    # the available-blocks column in the single mount line for a pinned -k path.
    lines = output.decode("ascii").splitlines()
    if len(lines) != 2:
        raise ValueError("cannot verify available device storage")
    fields = lines[1].split()
    if (len(fields) != 6 or not all(re.fullmatch(r"[0-9]+", part) for part in fields[1:4])
            or not re.fullmatch(r"[0-9]+%", fields[4])):
        raise ValueError("cannot verify available device storage")
    return int(fields[3]) * 1024


def _atomic_result(path: Path, value: dict) -> None:
    # Only the completed journal is renamed onto the well-known receipt name.
    # The new run directory is reserved first; a failed run has no success file.
    with tempfile.NamedTemporaryFile(mode="w", encoding="utf8", newline="\n",
                                     dir=path.parent, delete=False) as stream:
        tmp = Path(stream.name)
        try:
            json.dump(value, stream, sort_keys=True, indent=2)
            stream.write("\n")
            stream.flush()
            os.fsync(stream.fileno())
        except BaseException:
            stream.close()
            tmp.unlink()
            raise
    try:
        tmp.replace(path)
    finally:
        tmp.unlink(missing_ok=True)


def _device_context(adb, serial):
    current = doctor(adb, serial)
    if current["abi"] != ABI or current["kernel_machine"] != "aarch64":
        raise ValueError("native ARM64 required (arm64-v8a ABI and aarch64 kernel)")
    return current


def _wire_serial(adb) -> str:
    if any(os.environ.get(key) for key in (
        "ADB_SERVER_SOCKET", "ANDROID_ADB_SERVER_ADDRESS", "ANDROID_ADB_SERVER_PORT", "ADB_SERVER_PORT",
    )):
        raise ValueError("only the standard local ADB server and a single USB device are allowed")
    serial = _invoke(adb, "-d", "get-serialno", deadline=time.monotonic() + 12).decode("ascii").strip()
    assert_usb(adb, serial)
    return serial


def run(adb: Path, staged: Path, pin: str, out: Path | None, *, repeats: int = 3,
        timeout: int = 300, private_deck: Path | None = None, private_pin: str | None = None,
        _transport: tuple[str, Callable, Callable, str] | None = None) -> dict:
    if not 1 <= repeats <= 5 or not 30 <= timeout <= 900:
        raise ValueError("repeat count 1–5 and timeout 30–900 seconds required")
    if private_deck is not None and os.name == "nt":
        raise ValueError("the private deck phase requires Linux or macOS; synthetic Windows remains supported")
    if (private_deck is None) != (private_pin is None) or (out is None and private_deck is not None):
        raise ValueError("private phase requires a pinned deck and a new output directory")
    probe = staged / "probe"
    files = verify_staged(staged, pin, ABI)
    inventory_ok = verify_bundle(probe, ABI)
    staged = staged.resolve()
    probe = staged / "probe"
    need = SPACE_RESERVE + sum((staged / (rel if rel.startswith("python/") else f"probe/{rel}")).stat().st_size
                               for rel, _sha in files)
    checks = {rel: sha for rel, sha in files}
    if _transport is None:
        serial = _wire_serial(adb)
        check_target = lambda: assert_usb(adb, serial)
        check_context = lambda: _device_context(adb, serial)
        scope = "wired local Android ARM64 Native CLI; no APK, Flutter, or device UI"
        transfer = "wired"
    else:
        if private_deck is not None:
            raise ValueError("Termux path accepts synthetic vectors only")
        serial, check_target, check_context, scope = _transport
        transfer = "termux_loopback_wireless_debugging"
    check_target()
    ctx = check_context()
    deadline = time.monotonic() + timeout

    def current_device():
        check_target()
        if check_context() != ctx:
            raise ValueError("target or device boot changed; no receipt issued")

    def device(*args):
        return _invoke(adb, "-s", serial, *args, deadline=deadline)

    def shell(command):
        return device("shell", "-T", command).replace(b"\r\n", b"\n")

    free = _free_bytes(shell("df -k /data/local/tmp"))
    if free < need:
        raise ValueError(f"insufficient phone scratch storage (needs at least {need} bytes)")
    release = shell("getprop ro.build.version.release").decode("ascii").strip()
    if not re.fullmatch(r"[0-9][0-9.]{0,15}", release):
        # Numeric sdk level is already known and unambiguous.
        release = None
    summary = {
        "receipt_version": 1,
        "scope": scope, "transport": transfer,
        "android_abi": ABI, "kernel_machine": ctx["kernel_machine"], "android_api": ctx["android_api"],
        "page_size_bytes": ctx["page_size_bytes"], "android_release": release,
        "available_storage_before_bytes": free, "package_receipt_sha256": pin,
        "verified_local_payload_files": len(files), "verified_probe_manifest_files": inventory_ok,
        "native_cli_sha256": checks["tradelab_pine_smoke"], "libpython_sha256": checks["python/lib/libpython3.14.so"],
    }
    if out is None:
        current_device()
        return {**summary, "status": "preflight_only_no_execution"}
    out.mkdir(mode=0o700, parents=False, exist_ok=False)
    expected = probe / "vectors" / "expected.txt"
    with tempfile.TemporaryDirectory(prefix="tradelab-usb-") as temporary:
        work = Path(temporary)
        report = work / "trial.ndjson"
        staged_private = None
        if private_deck is not None:
            staged_private = work / "approved"
            record = copy_inputs(private_deck, private_pin, staged_private)
            need += sum(rec["bytes"] for rec in record["cases"])
            if free < need:
                raise ValueError("insufficient phone scratch storage for local private phase")
        current_device()
        remote = shell("umask 077; mktemp -d /data/local/tmp/tradelab-stage22.XXXXXXXX").decode("ascii").strip()
        if not REMOTE_PATH.fullmatch(remote):
            raise ValueError("could not create a safe, isolated phone scratch directory")
        try:
            shell(f"chmod 700 '{remote}'; mkdir -m 700 '{remote}/python'")
            device("push", str(staged / "python" / "lib"), f"{remote}/python/")
            for item in sorted(probe.iterdir()):
                device("push", str(item), f"{remote}/")
            # Compare the actual hash values with the independently pinned list
            # on the host (not a mutable device-side manifest). Batching bounds
            # the shell command below Windows CreateProcess's length limit.
            for index in range(0, len(files), 64):
                batch = files[index:index + 64]
                names = " ".join("'" + name + "'" for name, _sha in batch)
                actual = shell(f"cd '{remote}' && sha256sum {names}")
                expected_hashes = "".join(f"{sha}  {name}\n" for name, sha in batch).encode("ascii")
                if actual != expected_hashes:
                    raise ValueError("complete device transfer hash verification failed")
            native = (f"set -e; cd '{remote}'; chmod 700 ./tradelab_pine_smoke; "
                      f"LD_LIBRARY_PATH='{remote}:{remote}/python/lib' ./tradelab_pine_smoke "
                      f"'{remote}/python' '{remote}/modules'")
            trials = []
            for _ in range(repeats):
                start = time.monotonic()
                result = shell(f"{native} {SMOKE_ARGS}")
                seconds = time.monotonic() - start
                report.write_bytes(result)
                count = compare(expected, report)
                trials.append({"matched_frames": count, "transport_and_process_wall_seconds": round(seconds, 6)})
            summary.update(
                verified_transferred_payload_files=len(files), bionic_dynamic_link_and_cpython_initialized=True,
                synthetic_trials=trials, matched_linux_projection_sha256=digest(expected),
                prestart_cancellations_passed=repeats, observed_inflight_cancellations_passed=repeats,
            )
            if staged_private is not None:
                current_device()
                shell(f"mkdir -m 700 '{remote}/private'")
                cases = record["cases"]
                names = [case["file"] for case in cases]
                if not all(re.fullmatch(r"case-[1-6]\.json", name) for name in names):
                    raise ValueError("unsafe private case name")
                for name in names:
                    device("push", str(staged_private / name), f"{remote}/private/")
                paths = " ".join("private/" + name for name in names)
                wanted = "".join(f"{case['sha256']}  private/{case['file']}\n" for case in cases).encode("ascii")
                if shell(f"cd '{remote}' && sha256sum {paths}") != wanted:
                    raise ValueError("private transfer hash mismatch")
                private = private_compare(record, shell(f"ulimit -f 128; {native} {paths}"))
                # Do not put per-case cursor, raw engine data, or filenames in the shareable receipt.
                summary["private_local_usb_phase2"] = {
                    "matching_cases": private["matching_cases"],
                    "private_deck_receipt_sha256": private_pin,
                    "matched_projection_sha256": hashlib.sha256(
                        json.dumps([row["projection"] for row in private["cases"]],
                                   sort_keys=True, separators=(",", ":")).encode("utf8")
                    ).hexdigest(),
                }
            current_device()
        finally:
            # Do not remove anything from a different replacement target. If the
            # cable is disconnected, the receipt fails; locally remove the
            # runner-owned scratch directory after reconnecting the same phone.
            active_error = sys.exc_info()[0] is not None
            try:
                current_device()
                _invoke(adb, "-s", serial, "shell", "-T", f"rm -rf '{remote}' && test ! -e '{remote}'",
                        deadline=time.monotonic() + 12)
            except (OSError, ValueError, subprocess.SubprocessError):
                if not active_error:
                    raise
                print("تعذّر تنظيف مجلد الاختبار من الهاتف؛ أعد وصل الهاتف نفسه ونظّف مسار الاختبار المؤقت.",
                      file=sys.stderr)
    summary.update(status="passed", same_authorized_boot=True, scratch_cleaned=True)
    _atomic_result(out / "parity-receipt.json", summary)
    return summary


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("check", "run"))
    parser.add_argument("--package", type=Path, default=Path.cwd() / "cli")
    parser.add_argument("--receipt-sha256", required=True)
    parser.add_argument("--adb", type=Path, default=Path("adb"))
    parser.add_argument("--out", type=Path, default=Path("guest-new"))
    parser.add_argument("--repeats", type=int, default=3)
    parser.add_argument("--timeout", type=int, default=300)
    parser.add_argument("--private-deck", type=Path)
    parser.add_argument("--private-deck-sha256")
    args = parser.parse_args()
    try:
        result = run(args.adb, args.package, args.receipt_sha256, args.out if args.action == "run" else None,
                     repeats=args.repeats, timeout=args.timeout, private_deck=args.private_deck,
                     private_pin=args.private_deck_sha256)
    except (ValueError, OSError, subprocess.SubprocessError) as error:
        if isinstance(error, subprocess.SubprocessError):
            # Do not surface the command line (it may include the selected serial).
            parser.exit(2, "Android tool failed or timed out. Check local USB authorization.\n")
        parser.exit(2, f"Android check failed: {error}\n")
    print(json.dumps(result, sort_keys=True, indent=2))


if __name__ == "__main__":
    main()
