"""Build a reproducible code-only overlay for the existing owner-private deck."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import subprocess
import zipfile

from package_termux_private_replay import staged_engine
from termux_direct_capture import BASE


def digest(value):
    return hashlib.sha256(value).hexdigest()


def pack(repo, output):
    head = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=repo, text=True).strip()
    if head != BASE:
        raise ValueError("packaging requires the reviewed Stage 32 base plus staged qualification files")
    tree, source = staged_engine(repo)
    prefix = "quant_lab/replay_lab/"
    graph = "replay_lab/native_graph_bind.c"
    source["engine/" + graph] = subprocess.check_output(
        ["git", "show", ":" + "quant_lab/" + graph], cwd=repo)
    manifest = (json.dumps({"schema": 1, "source_base": BASE, "git_tree": tree,
        "files": {name: digest(raw) for name, raw in source.items()}}, sort_keys=True, indent=2) + "\n").encode()
    content = dict(source, **{"engine-manifest.json": manifest})
    for name in ("termux_direct_capture.py", "termux_private_replay.py",
                 "termux_native_tape.py", "TERMUX_DIRECT_CAPTURE_AR.md"):
        content[name] = subprocess.check_output(["git", "show", ":" + prefix + name], cwd=repo)
    fd = os.open(output, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    with os.fdopen(fd, "wb") as stream, zipfile.ZipFile(stream, "w") as archive:
        for name, raw in sorted(content.items()):
            item = zipfile.ZipInfo("TradeLab_Stage33_Direct_Capture/" + name, date_time=(1980, 1, 1, 0, 0, 0))
            item.external_attr = 0o100600 << 16
            archive.writestr(item, raw, compress_type=zipfile.ZIP_DEFLATED, compresslevel=9)
    return {"archive_sha256": digest(output.read_bytes()), "manifest_sha256": digest(manifest),
            "engine_files": len(source), "bytes": output.stat().st_size, "git_tree": tree}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    args = parser.parse_args()
    print(json.dumps(pack(args.repo, args.output), sort_keys=True))


if __name__ == "__main__":
    main()
