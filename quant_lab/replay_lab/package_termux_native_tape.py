"""Package the reviewed local C tape experiment and its pure Python dependency closure."""
import argparse
import ast
import hashlib
import json
import os
from pathlib import Path
import re
import zipfile


def digest(data):
    return hashlib.sha256(data).hexdigest()


def source_deck(root):
    roots = ["pine_replay_checkpoint_segments.py", "pine_replay_checkpoint_binary.py",
             "replay_lab/native_tape.c", "replay_lab/verify_native_tape.py"]
    files = {}
    expected = re.compile(r"(?:pine_[a-z0-9_]+\.py|replay_lab/(?:verify_native_tape\.py|native_tape\.c))")
    while roots:
        name = roots.pop()
        if name in files:
            continue
        source = root / name
        if not expected.fullmatch(name) or source.resolve(strict=True) != source or not source.is_file():
            raise ValueError(f"unexpected local dependency: {name}")
        raw = source.read_bytes()
        files[name] = raw
        if name.endswith(".py"):
            for node in ast.walk(ast.parse(raw, filename=name)):
                if isinstance(node, ast.Import):
                    modules = [alias.name.split(".")[0] for alias in node.names]
                elif isinstance(node, ast.ImportFrom) and node.level == 0 and node.module:
                    modules = [node.module.split(".")[0]]
                else:
                    continue
                roots.extend(x + ".py" for x in modules if (root / (x + ".py")).is_file())
    return files


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--source-root", type=Path, required=True, help="reviewed checkout's quant_lab directory")
    p.add_argument("--output", type=Path, required=True)
    args = p.parse_args()
    here = Path(__file__).resolve().parent
    files = source_deck(args.source_root.resolve(strict=True))
    manifest = (json.dumps({"schema": 1, "files": {name: digest(raw) for name, raw in files.items()}},
                           sort_keys=True, indent=2) + "\n").encode("ascii")
    members = {f"TradeLab_Termux_Native_Tape/src/{name}": raw for name, raw in files.items()}
    members.update({
        "TradeLab_Termux_Native_Tape/manifest.json": manifest,
        "TradeLab_Termux_Native_Tape/termux_native_tape.py": (here / "termux_native_tape.py").read_bytes(),
        "TradeLab_Termux_Native_Tape/README-AR.md": (here / "TERMUX_NATIVE_TAPE_AR.md").read_bytes(),
    })
    fd = os.open(args.output, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    with os.fdopen(fd, "wb") as stream, zipfile.ZipFile(stream, "w") as zipped:
        for name, raw in sorted(members.items()):
            member = zipfile.ZipInfo(name, date_time=(1980, 1, 1, 0, 0, 0))
            member.external_attr = 0o100600 << 16
            zipped.writestr(member, raw, compress_type=zipfile.ZIP_DEFLATED, compresslevel=9)
    print(json.dumps({"archive_sha256": digest(args.output.read_bytes()), "manifest_sha256": digest(manifest),
                      "files": len(files), "archive_bytes": args.output.stat().st_size}, sort_keys=True))


if __name__ == "__main__":
    main()
