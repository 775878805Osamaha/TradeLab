"""Bind real Flutter Linux captures to the checkout and its CI workflow head."""

import argparse
from hashlib import sha256
import json
from pathlib import Path
import re
import struct
import subprocess

PNG = b"\x89PNG\r\n\x1a\n"
MAX_FILES = 256
MAX_FILE_BYTES = 4 * 1024 * 1024


def manifest(root, head, checkout):
    if not all(re.fullmatch(r"[0-9a-f]{40}", item) for item in (head, checkout)):
        raise ValueError("A full workflow head and checkout SHA are required")
    names = sorted(root.glob("*.png"))
    if not 0 < len(names) <= MAX_FILES:
        raise ValueError("Expected a bounded set of rendered captures")
    images = []
    for path in names:
        if path.is_symlink() or not path.is_file():
            raise ValueError("Expected regular capture files")
        with path.open("rb") as source:
            data = source.read(MAX_FILE_BYTES + 1)
        if not 24 <= len(data) <= MAX_FILE_BYTES or data[:16] != PNG + b"\x00\x00\x00\x0dIHDR":
            raise ValueError(f"Invalid bounded PNG capture: {path.name}")
        width, height = struct.unpack(">II", data[16:24])
        if not (1 <= width <= 4096 and 1 <= height <= 4096):
            raise ValueError("Capture dimensions outside renderer bounds")
        images.append({"file": path.name, "width": width, "height": height,
                       "bytes": len(data), "sha256": sha256(data).hexdigest()})
    return {"schema": "tradelab.flutter-evidence.v1", "workflow_head": head,
            "checkout": checkout, "head_matches_checkout": head == checkout,
            "capture_environment": "flutter_widget_test_linux", "android_verified": False,
            "device_fps_verified": False, "tradingview_parity_verified": False, "images": images}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("capture_dir", type=Path)
    parser.add_argument("--head", required=True)
    args = parser.parse_args()
    checkout = subprocess.check_output(["git", "rev-parse", "HEAD"], text=True).strip()
    try:
        data = manifest(args.capture_dir, args.head, checkout)
        subprocess.run(["git", "merge-base", "--is-ancestor", args.head, checkout],
                       check=True)
    except (ValueError, OSError, subprocess.CalledProcessError) as error:
        parser.error(str(error))
    (args.capture_dir / "capture-provenance.json").write_text(
        json.dumps(data, indent=2, sort_keys=True) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()
