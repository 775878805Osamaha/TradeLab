"""Audit the entire offline native CLI package without building or installing an APK."""
from __future__ import annotations

import argparse
import json
import os
from pathlib import Path
import re
import shutil
import tempfile
import subprocess

from .android_stage11_gate import MACHINES, PAGE_BYTES
from .android_stage12_bundle import NATIVE, digest, verify_bundle

# Android public NDK dependencies used by the pinned CPython distribution.
SYSTEM = frozenset({"libc.so", "libdl.so", "liblog.so", "libm.so", "libz.so",
                    "libandroid.so", "libmediandk.so"})
REQUIRED = ("libpython3.14.so", "python3.14/encodings/__init__.py",
            "python3.14/importlib/__init__.py", "python3.14/os.py")


def inventory(root: Path) -> dict[str, Path]:
    root = root.resolve(strict=True)
    files = {}
    for parent, dirs, leaves in os.walk(root):
        directory = Path(parent)
        for name in dirs:
            if (directory / name).is_symlink():
                raise ValueError("unsupported symlinked directory")
        for name in sorted(leaves):
            path = directory / name
            if not path.resolve(strict=True).is_relative_to(root) or not path.is_file():
                raise ValueError(f"not a contained regular file: {path.relative_to(root)}")
            files[path.relative_to(root).as_posix()] = path
    return dict(sorted(files.items()))


def inspect(report: str, abi: str, *, executable: bool = False) -> dict:
    checks = (
        r"^\s*Class:\s*ELF64\s*$",
        r"^\s*Data:.*little endian\s*$",
        r"^\s*Type:\s*DYN\b",
        r"^\s*Machine:\s*" + re.escape(MACHINES[abi]) + r"\s*$",
    )
    if any(not re.search(p, report, re.M) for p in checks):
        raise ValueError("wrong Android ELF class, byte order, type or machine")
    if re.search(r"\((?:RPATH|RUNPATH|TEXTREL)\)|@GLIBC_", report):
        raise ValueError("forbidden linker path, text relocation or host GLIBC")
    interpreters = re.findall(r"Requesting program interpreter: ([^\]]+)", report)
    if interpreters != (["/system/bin/linker64"] if executable else []):
        raise ValueError("wrong ELF program interpreter")
    segments = []
    for line in report.splitlines():
        tokens = line.split()
        if not tokens or tokens[0] != "LOAD":
            continue
        offset, virtual = (int(value, 16) for value in tokens[1:3])
        alignment = int(tokens[-1], 16)
        if (alignment < PAGE_BYTES or alignment & (alignment - 1)
                or (offset - virtual) % alignment or "RWE" in "".join(tokens[6:-1])):
            raise ValueError("LOAD alignment or permissions are incompatible")
        segments.append(alignment)
    if not segments:
        raise ValueError("ELF has no LOAD segment")
    note = re.search(r"^\s*Android\s+0x[\da-f]+\s+[^\n]*?"
                     r"\s*description data:\s*([\da-f ]+)", report, re.M | re.I)
    if not note or len(bytes.fromhex(note[1])) < 4:
        raise ValueError("missing Android API note")
    api = int.from_bytes(bytes.fromhex(note[1])[:4], "little")
    if not 1 <= api <= 24:
        raise ValueError(f"minimum API {api} exceeds the API 24 package contract")
    needed = sorted(set(re.findall(r"\(NEEDED\).*\[([^\]]+)\]", report)))
    if any(not re.fullmatch(r"[a-zA-Z0-9_+.\-]+", name) for name in needed):
        raise ValueError("dependency is not a plain filename")
    sonames = re.findall(r"\(SONAME\).*\[([^\]]+)\]", report)
    if len(sonames) > 1 or (executable and sonames):
        raise ValueError("unexpected SONAME")
    return {"minimum_android_api": api, "load_alignments": segments,
            "needed": needed, "soname": sonames[0] if sonames else None}


# SQLite is not imported by the isolated Pine bridge. Exclude only its exact
# filenames for the Pine-only profile; full CPython remains a failing gate.
SQLITE_NATIVE = frozenset({"libsqlite3.so", "libsqlite3.so.0", "libsqlite3_python.so"})


def pine_only_sqlite(rel: str) -> bool:
    return rel in SQLITE_NATIVE or bool(re.fullmatch(
        r"python3\.14/lib-dynload/_sqlite3\.cpython-314-[a-zA-Z0-9_\-]+\.so", rel))


def cpython_test_suite_path(rel: str) -> bool:
    # This is CPython's top-level regression corpus; never strip unittest,
    # package-private fixtures, encodings, or any extension/module by name.
    return rel.startswith("python3.14/test/")


def check(prefix: Path, bundle: Path, abi: str, readelf: str = "readelf",
          *, pine_only: bool = False, omit_cpython_test_suite: bool = False) -> dict:
    verify_bundle(bundle, abi)
    core = inventory(prefix / "lib")
    if not set(REQUIRED) <= core.keys():
        raise ValueError("missing required Python standard library")
    excluded = [rel for rel in core if pine_only and pine_only_sqlite(rel)]
    omitted_tests = {rel for rel in core if omit_cpython_test_suite and cpython_test_suite_path(rel)}
    omitted = set(excluded) | omitted_tests
    files = {"python/lib/" + rel: p for rel, p in core.items() if rel not in omitted}
    files.update({"probe/" + rel: p for rel, p in inventory(bundle).items()})
    receipts, elf = {}, {}
    loader_dirs = {"python/lib", "probe"}
    for rel, path in sorted(files.items()):
        receipts[rel] = {"size": path.stat().st_size, "sha256": digest(path)}
        with path.open("rb") as stream:
            is_elf = stream.read(4) == b"\x7fELF"
        if not is_elf:
            if re.search(r"\.so(?:\.|$)", path.name) or rel in {"probe/" + n for n in NATIVE}:
                raise ValueError(f"expected native ELF: {rel}")
            continue
        try:
            report = subprocess.check_output(
                [readelf, "-h", "-lW", "-n", "-d", "--dyn-syms", "--wide", path],
                text=True, timeout=20)
            elf[rel] = inspect(report, abi, executable=rel == "probe/tradelab_pine_smoke")
        except (ValueError, subprocess.CalledProcessError) as exc:
            raise ValueError(f"{rel}: {exc}") from exc
    available = {}
    for rel in elf:
        path = Path(rel)
        if path.parent.as_posix() in loader_dirs:
            if path.name in available or path.name in SYSTEM:
                raise ValueError(f"native loader dependency shadowing: {path.name}")
            available[path.name] = rel
    for rel, record in elf.items():
        broken = set(record["needed"]) - SYSTEM - available.keys()
        if broken:
            raise ValueError(f"{rel}: unresolved loader dependencies {sorted(broken)}")
    return {"scope": "offline CLI static package gate, no Android execution or APK",
            "abi": abi, "page_size_bytes": PAGE_BYTES, "files": receipts, "elf": elf,
            "excluded_sqlite_native_paths": excluded,
            **({"omitted_cpython_test_suite_files": len(omitted_tests),
                "omitted_cpython_test_suite_bytes": sum(core[rel].stat().st_size for rel in omitted_tests)}
               if omit_cpython_test_suite else {}),
            "total_bytes": sum(x["size"] for x in receipts.values())}


def stage(prefix: Path, bundle: Path, destination: Path, abi: str,
          readelf: str = "readelf", *, pine_only: bool = False,
          omit_cpython_test_suite: bool = False) -> dict:
    """Materialize exactly the audited bytes, without ZIP, APK, or ADB actions."""
    destination = destination.absolute()
    if destination.exists() or destination.is_symlink():
        raise FileExistsError(destination)
    evidence = check(prefix, bundle, abi, readelf, pine_only=pine_only,
                     omit_cpython_test_suite=omit_cpython_test_suite)
    with tempfile.TemporaryDirectory(dir=destination.parent, prefix=".pine-stage-") as temp:
        target = Path(temp) / "package"
        for rel, receipt in evidence["files"].items():
            path = target / rel
            path.parent.mkdir(parents=True, exist_ok=True)
            if rel.startswith("python/lib/"):
                source = prefix / rel.removeprefix("python/")
            else:
                source = bundle / rel.removeprefix("probe/")
            shutil.copyfile(source, path)
            path.chmod(0o700 if rel == "probe/tradelab_pine_smoke" else 0o600)
            if path.stat().st_size != receipt["size"] or digest(path) != receipt["sha256"]:
                raise ValueError(f"source changed during staging: {rel}")
        (target / "package-receipt.json").write_text(
            json.dumps(evidence, indent=2) + "\n", encoding="utf-8")
        target.rename(destination)
    return evidence


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("prefix", type=Path)
    parser.add_argument("probe", type=Path)
    parser.add_argument("--abi", choices=tuple(MACHINES), default="arm64-v8a")
    parser.add_argument("--readelf", default="readelf")
    parser.add_argument("--pine-only", action="store_true", help="omit SQLite native dependencies")
    parser.add_argument("--omit-cpython-test-suite", action="store_true",
                        help="omit only the vendored CPython test suite, not runtime modules")
    parser.add_argument("--stage", type=Path, help="create a fresh audited CLI package directory")
    args = parser.parse_args()
    kwargs = {"abi": args.abi, "readelf": args.readelf, "pine_only": args.pine_only,
              "omit_cpython_test_suite": args.omit_cpython_test_suite}
    evidence = (stage(args.prefix, args.probe, args.stage, **kwargs) if args.stage
                else check(args.prefix, args.probe, **kwargs))
    print(json.dumps(evidence, indent=2))
