"""Bounded no-APK deployment, strict target preflight, and smoke parity evidence."""
from __future__ import annotations

import argparse
from collections.abc import Sequence
import hashlib
import json
import os
from pathlib import Path
import re
import signal
import subprocess

from .android_stage11_vectors import compare
from .android_stage12_bundle import digest, verify_bundle
from .android_stage16_verify import verify_staged


TARGETS = {"arm64-v8a": "aarch64", "x86_64": "x86_64"}
SERIAL = re.compile(r"[A-Za-z0-9.:-]+")
PAGES = (4096, 16384)
PAGE_COMMAND = """getconf PAGE_SIZE 2>/dev/null || getconf PAGESIZE 2>/dev/null ||
while read -r key kib unit; do
  if [ "$key" = "KernelPageSize:" ] && [ "$unit" = "kB" ]; then
    case "$kib" in 4|16) echo $((kib * 1024)); exit 0;; *) exit 1;; esac
  fi
done < /proc/self/smaps"""


def _target(abi: str, page: int) -> None:
    if abi not in TARGETS or type(page) is not int or page not in PAGES:
        raise ValueError("explicit Android ABI and supported page size required")


def preflight(adb: Path, serial: str, staged: Path, pin: str, abi: str, page: int) -> dict:
    """Read target properties and verify package; do not upload or execute the probe."""
    _target(abi, page)
    if not SERIAL.fullmatch(serial):
        raise ValueError("an explicit authorized ADB serial is required")
    payload = verify_staged(staged, pin, abi)
    probe_files = verify_bundle(staged / "probe", abi)

    def device(*cmd: str) -> str:
        proc = subprocess.run(
            [os.fspath(adb), "-s", serial, *cmd], capture_output=True, check=True, timeout=18,
            text=True,
        )
        return proc.stdout.strip()

    if device("get-state") != "device":
        raise ValueError("specified Android target is not online/authorized")
    observed_abi = device("shell", "getprop ro.product.cpu.abi")
    if observed_abi != abi:
        raise ValueError(f"target ABI mismatch: expected {abi}; observed {observed_abi!r}")
    observed_kernel = device("shell", "uname -m")
    if observed_kernel != TARGETS[abi]:
        raise ValueError(f"target kernel architecture mismatch: {observed_kernel!r}")
    sdk = device("shell", "getprop ro.build.version.sdk")
    if not re.fullmatch("[0-9]{1,4}", sdk) or int(sdk) < 24:
        raise ValueError(f"unsupported Android API: {sdk!r}")
    observed_page = device("shell", PAGE_COMMAND)
    if observed_page != str(page):
        raise ValueError(f"target page size mismatch: expected {page}; observed {observed_page!r}")
    return {
        "scope": "native CLI preflight only; no upload, execution or APK",
        "abi": abi,
        "kernel_machine": observed_kernel,
        "android_api": int(sdk),
        "page_size_bytes": page,
        "package_receipt_sha256": pin,
        "verified_local_payload_files": len(payload),
        "verified_local_probe_manifest_files": probe_files,
    }


def _load_guest_context(path: Path) -> dict[str, str]:
    parsed: dict[str, str] = {}
    for line in path.read_text(encoding="utf8").splitlines():
        field, sep, value = line.partition("=")
        if not sep or field in parsed:
            raise ValueError("invalid or ambiguous guest metadata line")
        parsed[field] = value
    return parsed


def parity_receipt(staged: Path, evidence: Path, context: dict, repeats: int) -> dict:
    """Recheck actual frames and package-bound transfer receipt, then seal evidence."""
    abi, page = context["abi"], context["page_size_bytes"]
    _target(abi, page)
    if type(repeats) is not int or not 1 <= repeats <= 5:
        raise ValueError("repeat count must be between 1 and 5")
    pin = context["package_receipt_sha256"]
    payload = verify_staged(staged, pin, abi)
    expected = staged / "probe" / "vectors" / "expected.txt"
    probe = verify_bundle(staged / "probe", abi)
    transferred = "".join(f"{sha}  {path}\n" for path, sha in payload)
    if (evidence / "device_sha256.txt").read_text(encoding="ascii") != transferred:
        raise ValueError("guest checksum list differs from the pinned package")
    guest = _load_guest_context(evidence / "guest.txt")
    if any(guest.get(key) != value for key, value in {
        "primary_abi": abi, "android_api": str(context["android_api"]),
        "page_size_bytes": str(page), "package_receipt_sha256": pin,
    }.items()):
        raise ValueError("guest metadata changed from preflight")
    line = (evidence / "device_checksum.log").read_text(encoding="utf8").strip()
    if line not in (
        f"Verified {len(payload)} guest round-trip payload files.",
        f"Verified {len(payload)} guest round-trip payload files (streamed tar).",
    ):
        raise ValueError("missing complete guest transfer verification")

    wall = (evidence / "wall.tsv").read_text(encoding="ascii").splitlines()
    if len(wall) != repeats + 1 or wall[0] != "trial\tadb_guest_wall_seconds":
        raise ValueError("invalid or incomplete guest timing observations")
    rows = []
    canonical = hashlib.sha256()
    for trial, stamp in enumerate(wall[1:], 1):
        if not re.fullmatch(rf"{trial}\t[0-9]+\.[0-9]+", stamp):
            raise ValueError("invalid guest timing observation")
        actual = evidence / f"result-{trial}.ndjson"
        n = compare(expected, actual)
        # The deterministic projection compared by compare() excludes timings.
        rows.append({
            "run": trial, "matching_frames": n,
            "adb_guest_wall_seconds": float(stamp.split("\t")[1]),
            "original_ndjson_sha256": digest(actual),
        })
        canonical.update(expected.read_bytes())

    return {
        "scope": "Android Bionic native CLI on synthetic vectors only; no APK or Dart on-device",
        "abi": abi, "kernel_machine": context["kernel_machine"],
        "android_api": context["android_api"], "page_size_bytes": page,
        "device_fingerprint": guest.get("build_fingerprint"), "qemu": guest.get("qemu") == "1",
        "package_receipt_sha256": pin,
        "verified_payload_files": len(payload), "verified_probe_manifest_files": probe,
        "native_contract_trials": rows,
        "linux_reference_ndjson_sha256": digest(expected),
        "matched_projection_all_trials_sha256": canonical.hexdigest(),
        "guest_metadata_sha256": digest(evidence / "guest.txt"),
        "device_checksum_log_sha256": digest(evidence / "device_checksum.log"),
        "timings_sha256": digest(evidence / "wall.tsv"),
    }


def run(adb: Path, serial: str, staged: Path, pin: str, abi: str, page: int,
        results: Path, *, repeats: int, timeout: int) -> dict:
    if results.exists() or results.is_symlink():
        raise ValueError("result directory must be new")
    if type(repeats) is not int or not 1 <= repeats <= 5:
        raise ValueError("repeat count must be between 1 and 5")
    if type(timeout) is not int or not 15 <= timeout <= 600:
        raise ValueError("deployment timeout must be between 15 and 600 seconds")
    context = preflight(adb, serial, staged, pin, abi, page)
    runner = Path(__file__).with_name("android_stage12_adb.sh")
    env = dict(os.environ, TL_STAGED_ROOT=str(staged.resolve()), TL_PACKAGE_RECEIPT_SHA256=pin,
               TL_EXPECTED_ANDROID_PAGE_SIZE=str(page))
    command = [
        "bash", os.fspath(runner), os.fspath(adb), serial, os.fspath(staged / "python"),
        os.fspath(staged / "probe"), os.fspath(results), str(repeats),
    ]
    # Give the runner a bounded budget. SIGINT reaches the runner's existing EXIT
    # cleanup path; if ADB is wedged, the whole local subprocess group is reaped.
    with subprocess.Popen(command, env=env, start_new_session=True, stdout=2) as proc:
        try:
            status = proc.wait(timeout=timeout)
        except subprocess.TimeoutExpired:
            os.killpg(proc.pid, signal.SIGINT)
            try:
                proc.wait(timeout=8)
            except subprocess.TimeoutExpired:
                os.killpg(proc.pid, signal.SIGKILL)
                proc.wait()
            raise
        if status:
            raise subprocess.CalledProcessError(status, command)
    receipt = parity_receipt(staged, results, context, repeats)
    receipt["prestart_cancellations_passed"] = repeats
    receipt["observed_inflight_cancellations_passed"] = repeats
    receipt["scope_note"] = "cancellation counts derive from successful native CLI trial exits"
    for name, value in (("preflight.json", context), ("parity-receipt.json", receipt)):
        with (results / name).open("x", encoding="utf8") as output:
            json.dump(value, output, sort_keys=True, indent=2)
            output.write("\n")
    return receipt


def main(args: Sequence[str] | None = None) -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("preflight", "run"))
    parser.add_argument("--adb", type=Path, required=True)
    parser.add_argument("--serial", required=True)
    parser.add_argument("--staged", type=Path, required=True)
    parser.add_argument("--receipt-sha256", required=True)
    parser.add_argument("--abi", choices=TARGETS, required=True)
    parser.add_argument("--page-size", choices=PAGES, required=True, type=int)
    parser.add_argument("--results", type=Path)
    parser.add_argument("--repeats", type=int, default=3)
    parser.add_argument("--timeout", type=int, default=240)
    opts = parser.parse_args(args)
    args = (opts.adb, opts.serial, opts.staged, opts.receipt_sha256, opts.abi, opts.page_size)
    if opts.action == "run":
        if opts.results is None:
            parser.error("run requires a new --results directory")
        outcome = run(*args, opts.results, repeats=opts.repeats, timeout=opts.timeout)
    else:
        outcome = preflight(*args)
    print(json.dumps(outcome, sort_keys=True, indent=2))


if __name__ == "__main__":
    main()
