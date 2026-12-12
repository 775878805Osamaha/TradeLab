"""Stage only executable offline Pine modules + synthetic test vectors for ADB."""
from __future__ import annotations

import argparse
import ast
import hashlib
import json
from pathlib import Path
import re
import shutil

from .android_stage11_vectors import fixtures

HERE = Path(__file__).resolve().parent
ENTRY = ("runtime_probe/__init__.py", "runtime_probe/native_wire.py",
         "runtime_probe/contract.py", "runtime_probe/worker.py")
NATIVE = ("libtradelab_pine.so", "tradelab_pine_smoke")
VECTORS = {"cancel_inflight.json", "historical.json", "replay.json", "realtime.json",
           "compile_error.json", "recovery.json", "expected.txt"}


def local_sources(root: Path) -> list[str]:
    """Find transitive engine sources without importing user data or code."""
    pending = list(ENTRY)
    found: set[str] = set()
    while pending:
        rel = pending.pop()
        if rel in found:
            continue
        path = root / rel
        if path.is_symlink() or not path.is_file():
            raise ValueError(f"missing regular engine source: {rel}")
        found.add(rel)
        for node in ast.walk(ast.parse(path.read_text(encoding="utf8"), filename=rel)):
            if isinstance(node, ast.Import):
                imports = [a.name for a in node.names]
            elif isinstance(node, ast.ImportFrom) and node.level == 0 and node.module:
                imports = [node.module]
            else:
                continue
            for name in imports:
                if re.fullmatch(r"pine_[a-z0-9_]+", name):
                    pending.append(name + ".py")
                elif (root / (name.split(".")[0] + ".py")).is_file():
                    raise ValueError(f"unexpected non-Pine local source: {name}")
    return sorted(found)


def digest(path: Path) -> str:
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def elf_abi(path: Path) -> str:
    with path.open("rb") as stream:
        header = stream.read(20)
    if (len(header) != 20 or header[:7] != b"\x7fELF\x02\x01\x01" or
            int.from_bytes(header[16:18], "little") != 3):
        raise ValueError(f"expected ELF64 little-endian DYN: {path.name}")
    abi = {62: "x86_64", 183: "arm64-v8a"}.get(int.from_bytes(header[18:20], "little"))
    if abi is None:
        raise ValueError(f"unsupported ELF machine: {path.name}")
    return abi


def verify_bundle(folder: Path, abi: str) -> int:
    manifest = json.loads((folder / "manifest.json").read_text(encoding="utf8"))
    if manifest.get("abi") != abi:
        raise ValueError("bundle does not match connected ABI")
    expected = manifest["files"]
    eligible = (set(NATIVE) | {"modules/" + rel for rel in local_sources(HERE.parent)} |
                {"vectors/" + name for name in VECTORS})
    if set(expected) != eligible:
        raise ValueError("unexpected payload paths")
    actual = {}
    for file in folder.rglob("*"):
        if file.is_symlink():
            raise ValueError("untrusted symlink in bundle")
        if file.is_file() and file != folder / "manifest.json":
            actual[file.relative_to(folder).as_posix()] = {
                "bytes": file.stat().st_size, "sha256": digest(file)}
    if actual != expected or any(elf_abi(folder / f) != abi for f in NATIVE):
        raise ValueError("bundle differs from its manifest or ABI")
    return len(actual)


def bundle(output: Path, link_products: Path, root: Path = HERE.parent):
    sources = local_sources(root)
    abis = {elf_abi(link_products / name) for name in NATIVE}
    if len(abis) != 1:
        raise ValueError("cross-linked products mismatch")
    if output.exists():
        raise FileExistsError(f"fresh output directory required: {output}")
    output.mkdir(parents=True)
    for rel in sources:
        target = output / "modules" / rel
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(root / rel, target)
    for name in NATIVE:
        source = link_products / name
        if source.is_symlink() or not source.is_file():
            raise ValueError(f"missing regular Android link product: {name}")
        target = output / name
        shutil.copy2(source, target)
    fixtures(output / "vectors")
    receipt = {
        "abi": abis.pop(),
        "scope": "synthetic offline Android command-line probe, not APK",
        "files": {p.relative_to(output).as_posix(): {"bytes": p.stat().st_size, "sha256": digest(p)}
                  for p in sorted(output.rglob("*")) if p.is_file()},
    }
    (output / "manifest.json").write_text(json.dumps(receipt, indent=2) + "\n", encoding="utf8")
    return receipt


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    parser.add_argument("link_products", type=Path)
    args = parser.parse_args()
    result = bundle(args.output, args.link_products)
    print(f"staged {len(result['files'])} manifest-tracked files")
