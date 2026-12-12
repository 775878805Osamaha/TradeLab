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
import sys

from .android_stage11_vectors import compare
from .android_stage12_bundle import digest, verify_bundle
from .android_stage16_verify import verify_staged
from .android_stage21_private import assert_usb, compare as compare_private, verify as verify_private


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


def doctor(adb: Path, serial: str) -> dict:
    """Inspect only one already-authorized ADB target; no upload, launch or pairing."""
    if not SERIAL.fullmatch(serial) or serial.startswith("-"):
        raise ValueError("an explicit authorized ADB serial is required")

    def device(*cmd: str) -> str:
        proc = subprocess.run(
            [*(os.fspath(word) for word in (adb if isinstance(adb, tuple) else (adb,))), "-s", serial, *cmd], capture_output=True, check=True, timeout=18,
            text=True,
        )
        return proc.stdout.strip()

    if device("get-state") != "device":
        raise ValueError("specified Android target is not online/authorized")
    observed_abi = device("shell", "getprop ro.product.cpu.abi")
    observed_kernel = device("shell", "uname -m")
    sdk = device("shell", "getprop ro.build.version.sdk")
    if not re.fullmatch("[0-9]{1,4}", sdk) or int(sdk) < 24:
        raise ValueError(f"unsupported Android API: {sdk!r}")
    observed_page = device("shell", PAGE_COMMAND)
    if observed_page not in ("4096", "16384"):
        raise ValueError(f"unsupported or unreported Android page size: {observed_page!r}")
    fingerprint = device("shell", "getprop ro.build.fingerprint")
    boot = device("shell", "cat /proc/sys/kernel/random/boot_id")
    if not (fingerprint and len(fingerprint) <= 512 and all(32 < ord(c) < 127 for c in fingerprint)
            and re.fullmatch(r"[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}", boot)):
        raise ValueError("cannot uniquely bind authorized target to Android boot identity")
    if device("shell", "getprop sys.boot_completed") != "1":
        raise ValueError("authorized device is online but Android has not completed booting")
    # Avoid retaining even the boot's ephemeral raw UUID in owner-shareable evidence.
    identity = hashlib.sha256(f"{fingerprint}\n{boot}".encode("ascii")).hexdigest()
    if device("shell", "cat /proc/sys/kernel/random/boot_id") != boot:
        raise ValueError("Android boot identity changed during target probe")
    return {
        "scope": "read-only Android target preflight; no upload, execution or APK",
        "abi": observed_abi, "kernel_machine": observed_kernel, "android_api": int(sdk),
        "page_size_bytes": int(observed_page), "device_fingerprint": fingerprint,
        "boot_binding_sha256": identity,
    }


def preflight(adb: Path, serial: str, staged: Path, pin: str, abi: str, page: int) -> dict:
    """Read target properties and verify package; do not upload or execute the probe."""
    _target(abi, page)
    if not SERIAL.fullmatch(serial) or serial.startswith("-"):
        raise ValueError("an explicit authorized ADB serial is required")
    payload = verify_staged(staged, pin, abi)
    probe_files = verify_bundle(staged / "probe", abi)
    context = doctor(adb, serial)
    if context["abi"] != abi:
        raise ValueError(f"target ABI mismatch: expected {abi}; observed {context['abi']!r}")
    if context["kernel_machine"] != TARGETS[abi]:
        raise ValueError(f"target kernel architecture mismatch: {context['kernel_machine']!r}")
    if context["page_size_bytes"] != page:
        raise ValueError(f"target page size mismatch: expected {page}; observed {context['page_size_bytes']}")
    return {
        **context,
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
        results: Path, *, repeats: int, timeout: int,
        private_deck: Path | None = None, private_pin: str | None = None) -> dict:
    if results.exists() or results.is_symlink():
        raise ValueError("result directory must be new")
    if type(repeats) is not int or not 1 <= repeats <= 5:
        raise ValueError("repeat count must be between 1 and 5")
    if type(timeout) is not int or not 15 <= timeout <= 600:
        raise ValueError("deployment timeout must be between 15 and 600 seconds")
    if (private_deck is None) != (private_pin is None):
        raise ValueError("a private deck must have an independently pinned receipt")
    private_cases = None
    if private_deck is not None:
        if abi != "arm64-v8a":
            raise ValueError("private phase 2 is restricted to a native ARM64 target")
        assert_usb(adb, serial)
        private_cases = verify_private(private_deck, private_pin)
    context = preflight(adb, serial, staged, pin, abi, page)
    runner = Path(__file__).with_name("android_stage12_adb.sh")
    env = dict(os.environ, TL_STAGED_ROOT=str(staged.resolve()), TL_PACKAGE_RECEIPT_SHA256=pin,
               TL_EXPECTED_ANDROID_PAGE_SIZE=str(page), TL_HOST_PYTHON=sys.executable,
               TL_EXPECTED_BOOT_BINDING=context["boot_binding_sha256"])
    # Do not inherit private workload paths from worker or launch environment.
    env.pop("TL_PRIVATE_DECK", None)
    env.pop("TL_PRIVATE_DECK_SHA256", None)
    if private_deck is not None:
        env.update(TL_PRIVATE_DECK=str(private_deck.resolve()), TL_PRIVATE_DECK_SHA256=private_pin)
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
    after = doctor(adb, serial)
    for key in ("boot_binding_sha256", "abi", "kernel_machine", "android_api", "page_size_bytes"):
        if after[key] != context[key]:
            raise ValueError("Android boot or target changed; no success receipt issued")
    receipt = parity_receipt(staged, results, context, repeats)
    receipt["same_authorized_boot_before_and_after_run"] = True
    receipt["boot_binding_sha256"] = context["boot_binding_sha256"]
    receipt["prestart_cancellations_passed"] = repeats
    receipt["observed_inflight_cancellations_passed"] = repeats
    receipt["scope_note"] = "cancellation counts derive from successful native CLI trial exits"
    if private_cases is not None:
        assert_usb(adb, serial)
        if verify_private(private_deck, private_pin) != private_cases:
            raise ValueError("private phase 2 inputs changed")
        with (results / "private-summary.ndjson").open("rb") as f:
            matched = compare_private(private_cases, f.read(65_537))
        receipt["private_local_usb_phase2"] = {
            **matched, "private_deck_receipt_sha256": private_pin,
        }
    for name, value in (("preflight.json", context), ("parity-receipt.json", receipt)):
        with (results / name).open("x", encoding="utf8") as output:
            json.dump(value, output, sort_keys=True, indent=2)
            output.write("\n")
    return receipt


def main(args: Sequence[str] | None = None) -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("doctor", "preflight", "run"))
    parser.add_argument("--adb", type=Path, required=True)
    parser.add_argument("--serial", required=True)
    parser.add_argument("--staged", type=Path)
    parser.add_argument("--receipt-sha256")
    parser.add_argument("--abi", choices=TARGETS)
    parser.add_argument("--page-size", choices=PAGES, type=int)
    parser.add_argument("--results", type=Path)
    parser.add_argument("--private-deck", type=Path)
    parser.add_argument("--private-deck-sha256")
    parser.add_argument("--repeats", type=int, default=3)
    parser.add_argument("--timeout", type=int, default=240)
    opts = parser.parse_args(args)
    if opts.action != "run" and (opts.private_deck is not None or opts.private_deck_sha256 is not None):
        parser.error("private phase 2 inputs may only be supplied to run")
    if opts.action == "doctor":
        print(json.dumps(doctor(opts.adb, opts.serial), sort_keys=True, indent=2))
        return
    if not (opts.staged and opts.receipt_sha256 and opts.abi and opts.page_size):
        parser.error("preflight and run require --staged, --receipt-sha256, --abi and --page-size")
    args = (opts.adb, opts.serial, opts.staged, opts.receipt_sha256, opts.abi, opts.page_size)
    if opts.action == "run":
        if opts.results is None:
            parser.error("run requires a new --results directory")
        outcome = run(*args, opts.results, repeats=opts.repeats, timeout=opts.timeout,
                      private_deck=opts.private_deck, private_pin=opts.private_deck_sha256)
    else:
        outcome = preflight(*args)
    print(json.dumps(outcome, sort_keys=True, indent=2))


if __name__ == "__main__":
    main()
