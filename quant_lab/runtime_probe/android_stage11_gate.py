"""Audit the NDK link products; this gate does not execute Android binaries."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import subprocess

EXPORTS = frozenset({
    "tl_runtime_abi", "tl_runtime_init", "tl_job_new", "tl_job_is_running",
    "tl_job_cancel", "tl_job_processed", "tl_job_run", "tl_job_free",
})
SYSTEM = {"libc.so", "libdl.so", "liblog.so", "libm.so"}
PAGE_BYTES = 16384
API = 24
MACHINES = {"arm64-v8a": "AArch64", "x86_64": "Advanced Micro Devices X86-64"}


def audit_elf(report, kind, abi="arm64-v8a"):
    if kind not in {"bridge", "python", "smoke"}:
        raise ValueError("unexpected artifact kind")
    machine = MACHINES.get(abi)
    if machine is None or not re.search(r"^\s*Machine:\s+" + re.escape(machine) + r"\s*$", report, re.M):
        raise ValueError(f"expected Android ELF machine for {abi}")
    if not re.search(r"^\s*Class:\s+ELF64\s*$", report, re.M):
        raise ValueError("expected ELF64")
    if not re.search(r"^\s*Type:\s+DYN\b", report, re.M):
        raise ValueError("expected shared object or PIE")
    note = re.search(r"^\s*Android\s+0x[\da-f]+\s+NT_[^\n]*\n"
                     r"\s*description data: ([\da-f ]+)", report, re.I | re.M)
    if not note or int.from_bytes(bytes.fromhex(note[1])[:4], "little") != API:
        raise ValueError("missing or wrong minimum Android API note")
    if re.search(r"\((?:RPATH|RUNPATH|TEXTREL)\)|@GLIBC_", report):
        raise ValueError("host linker paths, glibc, or text relocation not allowed")
    loads = []
    for match in re.finditer(r"^\s*LOAD\s+(0x[0-9a-f]+)\s+(0x[0-9a-f]+)\b([^\n]*)",
                             report, re.I | re.M):
        off, addr = (int(s, 16) for s in match.groups()[:2])
        align = int(match[3].split()[-1], 16)
        if align < PAGE_BYTES or off % PAGE_BYTES != addr % PAGE_BYTES:
            raise ValueError("LOAD segment incompatible with 16 KiB pages")
        loads.append(align)
    if not loads:
        raise ValueError("missing ELF LOAD segments")
    deps = set(re.findall(r"\(NEEDED\)\s+Shared library: \[([^\]]+)\]", report))
    sony = re.findall(r"\(SONAME\)\s+Library soname: \[([^\]]+)\]", report)
    if kind == "smoke":
        if "/system/bin/linker64]" not in report or sony:
            raise ValueError("smoke is not a standard Android 64-bit PIE")
        expected = "libtradelab_pine.so"
    else:
        if "Requesting program interpreter:" in report:
            raise ValueError("shared library contains a program interpreter")
        expected_soname = "libtradelab_pine.so" if kind == "bridge" else "libpython3.14.so"
        if sony != [expected_soname]:
            raise ValueError("unexpected shared object SONAME")
        expected = "libpython3.14.so" if kind == "bridge" else None
    if not {"libc.so"} <= deps or (expected is not None and expected not in deps):
        raise ValueError("missing Android libc or expected embedded dependency")
    if deps - SYSTEM - ({expected} if expected else set()):
        raise ValueError("unexpected embedded dependency")
    exported = set(re.findall(
        r"^\s*\d+:\s+[\da-f]+\s+\d+\s+FUNC\s+GLOBAL\s+DEFAULT\s+\d+\s+(\w+)",
        report, re.I | re.M))
    if kind == "bridge" and exported != EXPORTS:
        raise ValueError(f"wrong bridge ABI exports: {sorted(exported ^ EXPORTS)}")
    return {"min_api": API, "machine": machine, "elf_load_alignments": loads,
            "needed": sorted(deps),
            **({"exports": sorted(exported)} if kind == "bridge" else {})}


def verify(path, reader, kind, abi="arm64-v8a"):
    artifact = Path(path)
    report = subprocess.check_output(
        [reader, "-h", "-l", "-n", "-d", "--dyn-syms", "--wide", str(artifact)],
        text=True, timeout=30)
    return {**audit_elf(report, kind, abi),
            "sha256": hashlib.sha256(artifact.read_bytes()).hexdigest(),
            "bytes": artifact.stat().st_size}


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    for name in ("readelf", "python", "bridge", "smoke"):
        p.add_argument("--" + name, required=True)
    p.add_argument("--abi", choices=tuple(MACHINES), default="arm64-v8a")
    args = p.parse_args()
    print(json.dumps({name: verify(getattr(args, name), args.readelf, name, args.abi)
                      for name in ("python", "bridge", "smoke")}, indent=2))
