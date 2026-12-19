"""Build an owner-only, reproducible native CLI delivery from a reviewed link artifact."""
from __future__ import annotations

import argparse
import gzip
import json
import os
from pathlib import Path
import re
import shutil
import tarfile
import tempfile

from .android_stage12_bundle import bundle, digest, local_sources
from .android_stage15_package import stage
from .android_stage16_verify import verify_staged
from .android_stage18_device import TARGETS


NAME = "TradeLab_Android_Native_CLI"
C_SOURCES = ("android_stage11_smoke.c", "native.c", "native.h")
TOOLS = (
    "android_stage11_gate.py", "android_stage11_vectors.py", "android_stage12_adb.sh",
    "android_stage12_bundle.py", "android_stage15_package.py", "android_stage16_verify.py",
    "android_stage18_device.py", "android_gesture_frames.py", "android_frame_timeline.py",
    "android_motion_19.pbtxt", "ANDROID_MOTION_STAGE19.md", "ANDROID_GESTURE_FRAME_EVIDENCE.md",
    "benchmark.py", "ANDROID_STAGE20_LOCAL_DEVICE.md", "android_stage21_private.py",
    "ANDROID_STAGE21_PRIVATE_PHASE.md", "android_stage22_usb.py", "ANDROID_STAGE22_USB.md",
)
ROOT = Path(__file__).resolve().parents[1]


def _canonical(value: dict) -> bytes:
    return (json.dumps(value, indent=2, sort_keys=True) + "\n").encode("utf8")


def verify_native_sources(root: Path, pins: dict) -> dict:
    if set(pins) != set(C_SOURCES):
        raise ValueError("an independently reviewed native-input hash map is required")
    actual = {}
    for name, pin in sorted(pins.items()):
        source = root / "runtime_probe" / name
        if source.is_symlink() or not source.is_file() or (
            not isinstance(pin, str) or not re.fullmatch(r"[0-9a-f]{64}", pin)
        ):
            raise ValueError(f"invalid native source pin or file: {name}")
        actual[name] = digest(source)
        if actual[name] != pin:
            raise ValueError(f"native source changed; rebuild and review Android link products: {name}")
    return actual


def archive(tree: Path, output: Path) -> str:
    if not tree.is_dir() or tree.is_symlink():
        raise ValueError("a local staging tree is required")
    with output.open("xb") as file:
        output.chmod(0o600)
        with gzip.GzipFile(fileobj=file, mode="wb", filename="", mtime=0) as compressed:
            with tarfile.open(fileobj=compressed, mode="w|", format=tarfile.PAX_FORMAT) as tar:
                for path in sorted(tree.rglob("*")):
                    if path.is_symlink() or not (path.is_file() or path.is_dir()):
                        raise ValueError("unexpected staging member")
                    info = tar.gettarinfo(str(path), NAME + "/" + path.relative_to(tree).as_posix())
                    info.uid = info.gid = info.mtime = 0
                    info.uname = info.gname = ""
                    info.mode = 0o700 if path.is_dir() or path.name == "tradelab_pine_smoke" else 0o600
                    info.pax_headers = {}
                    if path.is_dir():
                        tar.addfile(info)
                    else:
                        with path.open("rb") as stream:
                            tar.addfile(info, stream)
    return digest(output)


def build(previous: Path, pin: str, pins: dict, output: Path, abi: str,
          revision: str, *, root: Path = ROOT) -> dict:
    if abi not in TARGETS or not re.fullmatch(r"[0-9a-f]{40}", revision):
        raise ValueError("explicit ABI and source revision required")
    if output.exists() or output.is_symlink():
        raise ValueError("fresh output archive required")
    actual = verify_native_sources(root, pins)
    old = dict(verify_staged(previous, pin, abi))
    with tempfile.TemporaryDirectory(dir=output.parent, prefix=".tl-native-") as temporary:
        work = Path(temporary)
        deliver = work / NAME
        deliver.mkdir(mode=0o700)
        new_probe = work / "probe"
        bundle(new_probe, previous / "probe", root=root)
        for name in ("libtradelab_pine.so", "tradelab_pine_smoke"):
            if digest(new_probe / name) != old[name]:
                raise ValueError("reviewed native artifact changed during package staging")
        new_cli = deliver / "cli"
        stage(previous / "python", new_probe, new_cli, abi, omit_cpython_test_suite=True)
        pin_new = digest(new_cli / "package-receipt.json")
        payload = verify_staged(new_cli, pin_new, abi)
        for rel, new_hash in payload:
            if rel.startswith("python/") and new_hash != old.get(rel):
                raise ValueError(f"CPython payload changed during staging: {rel}")
        host = deliver / "host" / "quant_lab"
        python_sources = set(local_sources(root))
        for rel in sorted(python_sources | {"runtime_probe/" + k for k in TOOLS}):
            source, target = root / rel, host / rel
            if not source.is_file() or source.is_symlink():
                raise ValueError(f"missing regular host source: {rel}")
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(source, target)
            if rel in python_sources and digest(target) != digest(new_cli / "probe" / "modules" / rel):
                raise ValueError(f"host/guest Python source drift: {rel}")
        for source, destination in (
            ("android_stage22_run.cmd", "run-windows.cmd"),
            ("android_stage22_run.sh", "run-linux.sh"),
            ("android_stage22_run.sh", "run-macos.sh"),
            ("ANDROID_STAGE22_USB.md", "README-AR.md"),
        ):
            source_file, destination_file = root / "runtime_probe" / source, deliver / destination
            if destination.endswith(".cmd"):
                dest_bytes = source_file.read_text(encoding="ascii").replace("\n", "\r\n")
                destination_file.write_bytes(dest_bytes.encode("ascii"))
            else:
                shutil.copyfile(source_file, destination_file)
        shutil.copyfile(root.parent / "LICENSE", deliver / "LICENSE-TradeLab.txt")
        receipt = {
            "abi": abi, "source_revision_label": revision, "native_inputs": actual,
            "native_payload_reused_from_reviewed_receipt_sha256": pin,
            "package_receipt_sha256": pin_new, "verified_payload_files": len(payload),
            "payload_bytes": sum((new_cli / (rel if rel.startswith("python/") else "probe/" + rel)).stat().st_size for rel, _ in payload),
            "required_source_review": "source revision identifies the caller-supplied integrated checkout",
            "limits": ["offline synthetic CLI vectors only", "no new native link",
                       "does not certify Android execution or 16 KiB device operation",
                       "no APK, Flutter FFI, original model fixtures or persistent-worker test"],
        }
        (deliver / "Runtime_Receipt.json").write_bytes(_canonical(receipt))
        (deliver / "READ_ME_FIRST.md").write_text(
            "# TradeLab offline Android Native CLI package\n\n"
            "Use a previously authorized ADB target; no APK or installation.\n"
            "Keep this archive private, and verify its independently sent SHA-256 before unpacking.\n"
            "For Android ARM64, use the wired USB Windows, Linux or macOS launcher and README-AR.md.\n"
            f"Inner package receipt SHA-256 for the runner: {pin_new}\n\n"
            "The script below is the legacy Linux/guest route. Select actual 4096 or 16384 page size.\n\n"
            "```sh\n"
            f"export RECEIPT_SHA256={pin_new}\n"
            f"export ABI={abi}\n"
            "export PYTHONPATH=host/quant_lab\n"
            "python3 -m runtime_probe.android_stage18_device doctor \\\n"
            "  --adb \"$ADB\" --serial \"$AUTHORIZED_SERIAL\"\n"
            "# Set TEST_PAGE to the observed page_size_bytes (4096 or 16384).\n"
            "python3 -m runtime_probe.android_stage18_device preflight \\\n"
            "  --adb \"$ADB\" --serial \"$AUTHORIZED_SERIAL\" --staged cli \\\n"
            "  --abi \"$ABI\" --page-size \"$TEST_PAGE\" --receipt-sha256 \"$RECEIPT_SHA256\"\n"
            "python3 -m runtime_probe.android_stage18_device run \\\n"
            "  --adb \"$ADB\" --serial \"$AUTHORIZED_SERIAL\" --staged cli \\\n"
            "  --abi \"$ABI\" --page-size \"$TEST_PAGE\" --receipt-sha256 \"$RECEIPT_SHA256\" \\\n"
            "  --results guest-new --repeats 3\n"
            "```\n\n"
            "These vectors do not establish performance or parity of full Pine models or Flutter. "
            "Do not add user data to the archive or use final-holdout datasets. "
            "See host/quant_lab/runtime_probe/ANDROID_MOTION_STAGE19.md for separate frame trace setup.\n\n"
            "For the optional locally authored second phase, see "
            "host/quant_lab/runtime_probe/ANDROID_STAGE21_PRIVATE_PHASE.md. "
            "No private inputs are shipped.\n",
            encoding="utf-8",
        )
        rows = [f"{digest(file)}  {file.relative_to(deliver).as_posix()}"
                for file in sorted(deliver.rglob("*")) if file.is_file()]
        (deliver / "SHA256SUMS.txt").write_text("\n".join(rows) + "\n", encoding="ascii")
        # Validate and hash temporary complete archive before publishing it with no clobber.
        staged_archive = work / "delivery.tar.gz"
        archive_pin = archive(deliver, staged_archive)
        with staged_archive.open("rb") as staged_stream:
            os.fsync(staged_stream.fileno())
        os.link(staged_archive, output)
        receipt.update(archive_sha256=archive_pin, archive_bytes=output.stat().st_size)
        return receipt


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    for field in ("previous", "native-source-pins", "output"):
        parser.add_argument("--" + field, type=Path, required=True)
    parser.add_argument("--receipt-sha256", required=True)
    parser.add_argument("--abi", choices=TARGETS, required=True)
    parser.add_argument("--source-revision", required=True)
    args = parser.parse_args()
    pins = json.loads(args.native_source_pins.read_bytes())
    print(json.dumps(build(args.previous, args.receipt_sha256, pins, args.output,
                           args.abi, args.source_revision), indent=2, sort_keys=True))


if __name__ == "__main__":
    main()
