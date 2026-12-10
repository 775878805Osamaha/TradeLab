"""Verify the exact audited no-APK payload and generate a device checksum list."""
from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path
import re

from .android_stage12_bundle import NATIVE, digest
from .android_stage15_package import MACHINES, REQUIRED, inventory

_HEX = re.compile(r"[0-9a-f]{64}")
# In a sha256sum check line these characters require no escaping on any target.
_SEGMENT = re.compile(r"[A-Za-z0-9_.+-]+")


def _device_name(name: str) -> str:
    chunks = name.split("/")
    if (any(not _SEGMENT.fullmatch(piece) or piece in {".", ".."} for piece in chunks)
            or not (name.startswith("python/lib/") or name.startswith("probe/"))):
        raise ValueError(f"unverifiable package path: {name!r}")
    return name.removeprefix("probe/")


def verify_staged(root: Path, receipt_sha256: str, abi: str) -> list[tuple[str, str]]:
    """Return validated (guest-relative path, SHA-256) pairs for all payload files.

    The expected hash is supplied independently, not discovered from the staged
    directory. This check detects drift from the audited artifact rather than
    replacing the ELF/static audit or vouching for an untrusted receipt.
    """
    if not _HEX.fullmatch(receipt_sha256) or abi not in MACHINES or root.is_symlink():
        raise ValueError("expected an independently pinned receipt, supported ABI and regular root")
    receipt = root / "package-receipt.json"
    if receipt.is_symlink() or not receipt.is_file():
        raise ValueError("missing regular package receipt")
    raw = receipt.read_bytes()
    if hashlib.sha256(raw).hexdigest() != receipt_sha256:
        raise ValueError("package receipt SHA-256 mismatch")
    attested = json.loads(raw)
    if attested.get("abi") != abi:
        raise ValueError("package receipt does not match device ABI")
    if set(p.name for p in root.iterdir()) != {"python", "probe", receipt.name}:
        raise ValueError("unexpected package root entry")
    if not all((root / name).is_dir() for name in ("python", "probe")):
        raise ValueError("missing package directories")
    files = attested["files"]
    if not isinstance(files, dict):
        raise ValueError("invalid package file inventory")
    required = ({"python/lib/" + name for name in REQUIRED}
                | {"probe/" + name for name in (*NATIVE, "manifest.json")})
    found = inventory(root)
    if set(found) != (set(files) | {receipt.name}) or not required <= set(files):
        raise ValueError("staged files differ from audited inventory")
    result = {}
    for name, record in files.items():
        guest = _device_name(name)
        source = found[name]
        if (guest in result or source.is_symlink() or set(record) != {"size", "sha256"}
                or not _HEX.fullmatch(record["sha256"]) or source.stat().st_size != record["size"]
                or digest(source) != record["sha256"]):
            raise ValueError(f"staged payload does not match audited bytes: {name}")
        result[guest] = record["sha256"]
    return sorted(result.items())


def verify_round_trip(root: Path, checksum_file: Path) -> int:
    """Verify bytes retrieved from a fresh ADB guest transfer, before execution."""
    expected: dict[str, str] = {}
    for line in checksum_file.read_text(encoding="ascii").splitlines():
        match = re.fullmatch(r"([0-9a-f]{64})  (.+)", line)
        if match is None:
            raise ValueError("invalid guest checksum record")
        sha, name = match.groups()
        # Reuse the same allowed segment check without stripping guest prefixes.
        _device_name("probe/" + name)
        if name in expected:
            raise ValueError(f"duplicate guest path: {name}")
        expected[name] = sha
    found = inventory(root)
    if not expected or set(expected) != set(found):
        raise ValueError("guest round-trip inventory differs from audited payload")
    for name, file in found.items():
        if file.is_symlink() or digest(file) != expected[name]:
            raise ValueError(f"guest round-trip SHA-256 mismatch: {name}")
    return len(found)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("staged", type=Path)
    parser.add_argument("receipt_sha256_or_checksum_file")
    parser.add_argument("abi", nargs="?", choices=tuple(MACHINES))
    parser.add_argument("--round-trip", action="store_true")
    args = parser.parse_args()
    if args.round_trip:
        if args.abi:
            parser.error("do not pass ABI with --round-trip")
        count = verify_round_trip(args.staged, Path(args.receipt_sha256_or_checksum_file))
        print(f"Verified {count} guest round-trip payload files.")
    else:
        if not args.abi:
            parser.error("audited stage verification requires ABI")
        for path, sha in verify_staged(args.staged, args.receipt_sha256_or_checksum_file, args.abi):
            print(f"{sha}  {path}")


if __name__ == "__main__":
    main()
