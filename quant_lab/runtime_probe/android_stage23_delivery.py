"""Rewrap the pinned Stage 22 ARM64 payload for phone-only Termux; never rebuild native code."""
from __future__ import annotations

import argparse
import gzip
import hashlib
import io
import json
from pathlib import Path, PurePosixPath
import tarfile
import tempfile

from .android_stage23_termux import PIN
from .android_stage12_bundle import digest
from .android_stage16_verify import verify_staged

ARCHIVE = "6877ffc4cd7dde9337e6f96f1e752010bcc203e31d8b964f98f3a38394eb0aa7"
ROOT = "TradeLab_Android_Native_CLI"
MAX_BYTES = 100 << 20


def build(source: Path, output: Path) -> dict:
    if digest(source) != ARCHIVE:
        raise ValueError("not the pinned Stage 22 delivered archive")
    files: dict[str, bytes] = {}
    with tarfile.open(source, mode="r:gz") as original:
        size = 0
        for member in original:
            path = PurePosixPath(member.name)
            if (not path.parts or path.parts[0] != ROOT or ".." in path.parts
                    or member.size < 0 or len(files) > 1024):
                raise ValueError("unsafe release archive member")
            if member.isdir():
                continue
            size += member.size
            if not member.isreg() or size > MAX_BYTES or path.as_posix() in files:
                raise ValueError("non-file, oversize, or duplicate release archive member")
            stream = original.extractfile(member)
            if stream is None:
                raise ValueError("missing release archive member data")
            with stream:
                files[path.as_posix()] = stream.read()
    prefix = ROOT + "/"
    manifest = files.pop(prefix + "SHA256SUMS.txt")
    if manifest != _manifest(files):
        # Existing release sort convention differs on some platforms;
        # compare verified sets without accepting duplicates.
        if sorted(manifest.splitlines()) != sorted(_manifest(files).splitlines()):
            raise ValueError("source archive manifest mismatch")
    receipt_bytes = files[prefix + "cli/package-receipt.json"]
    if hashlib.sha256(receipt_bytes).hexdigest() != PIN:
        raise ValueError("unexpected native payload receipt")
    receipt = json.loads(files[prefix + "Runtime_Receipt.json"])
    here = Path(__file__).resolve().parent
    native = {
        filename: digest(here / filename) for filename in receipt["native_inputs"]
    }
    if native != receipt["native_inputs"]:
        raise ValueError("native source files differ from those in the reviewed payload receipt")
    for name in ("android_stage18_device.py", "android_stage22_usb.py", "android_stage23_termux.py"):
        files[prefix + "host/quant_lab/runtime_probe/" + name] = (here / name).read_bytes()
    files[prefix + "run-termux.sh"] = (here / "android_stage23_termux.sh").read_bytes()
    files[prefix + "README-TERMUX-AR.md"] = (here / "ANDROID_STAGE23_TERMUX.md").read_bytes()
    files[prefix + "TERMUX-RECEIPT.json"] = (json.dumps({
        "schema": 1,
        "scope": "synthetic payload rewrap; Termux host transport only; no Android execution claimed",
        "stage22_delivered_archive_sha256": ARCHIVE,
        "native_payload_receipt_sha256": PIN,
        "native_runtime_revision": receipt["source_revision_label"],
        "native_inputs": native,
        "native_payload_files_expected": receipt["verified_payload_files"],
    }, sort_keys=True, indent=2) + "\n").encode()
    files[prefix + "SHA256SUMS.txt"] = _manifest(files)
    # Validate the complete staged native inventory as archived, not just the wrapper.
    with tempfile.TemporaryDirectory() as scratch:
        staging = Path(scratch) / "cli"
        for key, value in files.items():
            if key.startswith(prefix + "cli/"):
                p = staging / key.removeprefix(prefix + "cli/")
                p.parent.mkdir(parents=True, exist_ok=True)
                p.write_bytes(value)
        count = len(verify_staged(staging, PIN, "arm64-v8a"))
    if count != receipt["verified_payload_files"]:
        raise ValueError("native payload count mismatch")
    if output.exists():
        raise ValueError("refusing to overwrite an existing release archive")
    with output.open("xb") as raw:
        with gzip.GzipFile(filename="", fileobj=raw, mode="wb", mtime=0) as compressed:
            with tarfile.open(fileobj=compressed, mode="w|") as packed:
                for name, data in sorted(files.items()):
                    info = tarfile.TarInfo(name)
                    info.mode = 0o755 if name.endswith(".sh") or name.endswith("/tradelab_pine_smoke") else 0o644
                    info.size = len(data)
                    packed.addfile(info, io.BytesIO(data))
    return {"archive_sha256": digest(output), "archive_bytes": output.stat().st_size,
            "manifest_entries": len(files) - 1, "verified_native_payload_files": count,
            "native_source_revision": receipt["source_revision_label"], "native_payload_receipt_sha256": PIN}


def _manifest(files: dict[str, bytes]) -> bytes:
    return "".join(f"{hashlib.sha256(data).hexdigest()}  {key.removeprefix(ROOT + '/') }\n"
                   for key, data in sorted(files.items())).encode("ascii")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("stage22_archive", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    print(json.dumps(build(args.stage22_archive, args.output), sort_keys=True, indent=2))


if __name__ == "__main__":
    main()
