"""Run the pinned Android ARM64 synthetic CLI directly in Termux, without ADB."""
from __future__ import annotations

import argparse
import errno
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import time


ABI = "arm64-v8a"
PIN = "0c65a339819d53e91711688916bff825e2fece3d180bd22b7dee47775bed8b2d"
HOST_MANIFEST_SHA256 = "3775a392b2684c87d5401607f8b519faa4b1f1a7d2f84b39140755532006f60c"
PRIVATE_HOME = re.compile(r"/data/(?:data|user/[0-9]+)/com\.termux/files/home")
GETPROP = "/system/bin/getprop"
MAX_RESPONSE = 1 << 20
TIMEOUT = 40


DIRECT_HINTS = {
    "DIRECT_TERMUX_PRIVATE_REQUIRED": "Run inside the private home of the official Termux app, without root.",
    "DIRECT_BUNDLE_DIRECTORY_REQUIRED": "Enter the existing extracted TradeLab_Android_Native_CLI folder and try again.",
    "DIRECT_ANDROID_ARM64_REQUIRED": "This synthetic launcher requires Android 11+ and ARM64.",
    "DIRECT_PAGE_SIZE_UNSUPPORTED": "The reported memory page size is not supported.",
    "DIRECT_EXEC_BIT_MISSING": "The verified native executable is not accessible with execute permission here.",
    "DIRECT_EXEC_DENIED": "Android denied execution. No security bypass was attempted.",
    "DIRECT_LINKER_UNAVAILABLE": "Android could not load the pinned native program or its libraries.",
    "DIRECT_CPYTHON_INIT_FAILED": "The bundled Python runtime did not initialize.",
    "DIRECT_NATIVE_TIMEOUT": "The native synthetic test exceeded its time limit.",
    "DIRECT_NATIVE_FAILED": "The native synthetic test exited without a valid result.",
    "DIRECT_FRAME_SIZE_INVALID": "The native output did not fit the verified response bounds.",
    "DIRECT_ORACLE_MISMATCH": "The synthetic result did not match the pinned reference. No receipt was written.",
    "DIRECT_OUTPUT_EXISTS": "A previous output folder already exists. No existing receipt was overwritten.",
    "DIRECT_OUTPUT_NOT_PRIVATE": "The output path is not a regular private test directory.",
    "DIRECT_HOST_INTEGRITY_FAILED": "The original helper files no longer match the verified download.",
    "DIRECT_ISOLATED_PYTHON_REQUIRED": "Start the launcher with python -I.",
    "DIRECT_VERIFIED_HOST_REQUIRED": "The existing verified host modules could not be found.",
}


class DirectError(ValueError):
    """A stage-only code with no raw command, paths, or device values."""


def checked_root() -> Path:
    root = Path.cwd().resolve()
    home = Path.home().resolve()
    uid = os.geteuid() if hasattr(os, "geteuid") else -1
    if (uid < 10000 or not PRIVATE_HOME.fullmatch(str(home))
            or not os.environ.get("TERMUX_VERSION") or not Path(GETPROP).is_file()
            or home.stat().st_uid != uid):
        raise DirectError("DIRECT_TERMUX_PRIVATE_REQUIRED")
    if (root == home or not root.is_relative_to(home)
            or root.name != "TradeLab_Android_Native_CLI" or root.stat().st_uid != uid):
        raise DirectError("DIRECT_BUNDLE_DIRECTORY_REQUIRED")
    return root


def verify_host(root: Path) -> Path:
    """Authenticate *before* importing any bundle-supplied Python module."""
    manifest = root / "SHA256SUMS.txt"
    host = root / "host"
    if manifest.is_symlink() or not manifest.is_file() or host.is_symlink() or not host.is_dir():
        raise DirectError("DIRECT_VERIFIED_HOST_REQUIRED")
    with manifest.open("rb") as stream:
        raw = stream.read((256 << 10) + 1)
    if len(raw) > 256 << 10 or hashlib.sha256(raw).hexdigest() != HOST_MANIFEST_SHA256:
        raise DirectError("DIRECT_HOST_INTEGRITY_FAILED")
    hashes = {}
    for line in raw.decode("ascii").splitlines():
        digest, name = line.split("  ", 1)
        if name.startswith("host/"):
            hashes[name] = digest
    found = set()
    for folder, dirs, files in os.walk(host, followlinks=False):
        for dirname in dirs:
            if (Path(folder) / dirname).is_symlink():
                raise DirectError("DIRECT_HOST_INTEGRITY_FAILED")
        # The fresh private cache prefix used by main makes existing bytecode inert.
        dirs[:] = [d for d in dirs if d != "__pycache__"]
        for filename in files:
            path = Path(folder) / filename
            name = path.relative_to(root).as_posix()
            if path.is_symlink() or not path.is_file() or name not in hashes:
                raise DirectError("DIRECT_HOST_INTEGRITY_FAILED")
            with path.open("rb") as stream:
                digest = hashlib.file_digest(stream, "sha256").hexdigest()
            if digest != hashes[name]:
                raise DirectError("DIRECT_HOST_INTEGRITY_FAILED")
            found.add(name)
    module_root = host / "quant_lab"
    if not hashes or found != hashes.keys() or not module_root.is_dir():
        raise DirectError("DIRECT_HOST_INTEGRITY_FAILED")
    return module_root


def android_context() -> dict:
    def prop(key):
        return subprocess.run([GETPROP, key], check=True, capture_output=True, text=True,
                              timeout=5, env={"PATH": "/system/bin"}).stdout.strip()
    sdk, abi = prop("ro.build.version.sdk"), prop("ro.product.cpu.abi")
    page = os.sysconf("SC_PAGE_SIZE")
    if (not re.fullmatch(r"[0-9]{2,3}", sdk) or int(sdk) < 30
            or abi != ABI or os.uname().machine != "aarch64"):
        raise DirectError("DIRECT_ANDROID_ARM64_REQUIRED")
    if page not in (4096, 16384):
        raise DirectError("DIRECT_PAGE_SIZE_UNSUPPORTED")
    return {"android_api": int(sdk), "android_abi": ABI, "page_size_bytes": page,
            "kernel_machine": "aarch64"}


def sanitized_env(root: Path, home: Path) -> dict:
    # Do not inherit Termux loader shims, Python initialization, ADB,
    # user tokens or shell variables into the audited native executable.
    return {
        "PATH": "/system/bin",
        "HOME": str(home),
        "TMPDIR": str(home),
        "ANDROID_ROOT": "/system",
        "ANDROID_DATA": "/data",
        "LD_LIBRARY_PATH": f"{root / 'cli/probe'}:{root / 'cli/python/lib'}",
        "LC_ALL": "C.UTF-8",
    }


def native_trial(root: Path, scratch: Path, args: list[str]) -> float:
    probe = root / "cli/probe"
    binary = probe / "tradelab_pine_smoke"
    start = time.monotonic()
    try:
        result = subprocess.run(
            [str(binary), str(root / "cli/python"), str(probe / "modules"), *args],
            cwd=probe, env=sanitized_env(root, scratch.parent), capture_output=True,
            stdin=subprocess.DEVNULL, check=False, timeout=TIMEOUT,
        )
    except PermissionError:
        raise DirectError("DIRECT_EXEC_DENIED") from None
    except FileNotFoundError:
        raise DirectError("DIRECT_LINKER_UNAVAILABLE") from None
    except subprocess.TimeoutExpired:
        raise DirectError("DIRECT_NATIVE_TIMEOUT") from None
    except OSError as error:
        if error.errno in (errno.ENOEXEC, errno.ELIBBAD):
            raise DirectError("DIRECT_LINKER_UNAVAILABLE") from None
        raise
    if result.returncode:
        # Match only the audited C driver's fixed prefixes; never disclose stderr.
        if result.stderr.startswith(b"runtime init failed:"):
            raise DirectError("DIRECT_CPYTHON_INIT_FAILED")
        if b"CANNOT LINK EXECUTABLE" in result.stderr:
            raise DirectError("DIRECT_LINKER_UNAVAILABLE")
        raise DirectError("DIRECT_NATIVE_FAILED")
    if not 0 < len(result.stdout) <= MAX_RESPONSE:
        raise DirectError("DIRECT_FRAME_SIZE_INVALID")
    scratch.write_bytes(result.stdout)
    return round(time.monotonic() - start, 6)


def execute(action: str, root: Path) -> dict:
    from runtime_probe import android_stage22_usb as usb

    if action not in {"check", "run"}:
        raise DirectError("DIRECT_ACTION_INVALID")
    context = android_context()
    probe = root / "cli/probe"
    files = usb.verify_staged(root / "cli", PIN, ABI)
    inventory = usb.verify_bundle(probe, ABI)
    if not os.access(probe / "tradelab_pine_smoke", os.X_OK):
        raise DirectError("DIRECT_EXEC_BIT_MISSING")
    file_hashes = dict(files)
    summary = {
        "receipt_version": 1,
        "scope": "Android ARM64 synthetic Native CLI only; Termux private app process; no APK, ADB, Flutter, or device UI",
        "transport": "termux_private_direct",
        **context,
        "package_receipt_sha256": PIN,
        "verified_local_payload_files": len(files),
        "verified_probe_manifest_files": inventory,
        "native_cli_sha256": file_hashes["tradelab_pine_smoke"],
        "libpython_sha256": file_hashes["python/lib/libpython3.14.so"],
    }
    if action == "check":
        return {**summary, "status": "preflight_only_no_execution"}
    journal = root / "guest-direct"
    if journal.is_symlink():
        raise DirectError("DIRECT_OUTPUT_NOT_PRIVATE")
    # A fresh owner-only attempt directory stores no output unless all 3 trials pass.
    try:
        journal.mkdir(mode=0o700)
    except FileExistsError:
        raise DirectError("DIRECT_OUTPUT_EXISTS") from None
    expected = probe / "vectors/expected.txt"
    passed = False
    try:
        with tempfile.TemporaryDirectory(prefix="trial-", dir=journal) as td:
            actual = Path(td) / "actual.ndjson"
            trials = []
            for _ in range(3):
                duration = native_trial(root, actual, usb.SMOKE_ARGS.split())
                try:
                    count = usb.compare(expected, actual)
                except (UnicodeError, ValueError, TypeError, KeyError, AttributeError):
                    raise DirectError("DIRECT_ORACLE_MISMATCH") from None
                trials.append({"matched_frames": count, "process_wall_seconds": duration})
        summary.update(
            status="passed", bionic_dynamic_link_and_cpython_initialized=True,
            synthetic_trials=trials, matched_linux_projection_sha256=usb.digest(expected),
            prestart_cancellations_passed=3, observed_inflight_cancellations_passed=3,
            scratch_cleaned=True,
        )
        usb._atomic_result(journal / "parity-receipt.json", summary)
        passed = True
    finally:
        if not passed:
            # Never recursively delete an arbitrary target; remove only our empty dir.
            try:
                journal.rmdir()
            except OSError:
                pass
    return summary


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("check", "run"))
    args = parser.parse_args()
    try:
        if not sys.flags.isolated:
            raise DirectError("DIRECT_ISOLATED_PYTHON_REQUIRED")
        root = checked_root()
        host = verify_host(root)
        with tempfile.TemporaryDirectory(prefix=".direct-pycache-", dir=root) as cache:
            sys.pycache_prefix = cache
            sys.dont_write_bytecode = True
            sys.path.insert(0, str(host))
            result = execute(args.action, root)
    except DirectError as error:
        code = str(error)
        parser.exit(2, f"{code} - {DIRECT_HINTS.get(code, 'Direct test did not complete.')}\n")
    except KeyboardInterrupt:
        parser.exit(130, "DIRECT_CANCELLED - Test cancelled.\n")
    except (ModuleNotFoundError, ImportError):
        parser.exit(2, "DIRECT_HOST_MODULE_UNAVAILABLE - Verified host modules are unavailable.\n")
    except (OSError, ValueError, TypeError, KeyError, AttributeError, subprocess.SubprocessError):
        parser.exit(2, "DIRECT_LOCAL_OR_PAYLOAD_CHECK_FAILED - Local setup or package verification did not pass.\n")
    print(json.dumps(result, indent=2, sort_keys=True))


if __name__ == "__main__":
    main()
