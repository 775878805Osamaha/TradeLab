"""Owner-only packaging. Use only the approved R2 archive and four causal development oracles."""
import argparse
import ast
import hashlib
import os
from pathlib import Path
import subprocess
import zipfile

from termux_private_replay import PRIVATE, _relative_allowed

R2_PIN = "6f34c952924ce944b8c5bf585c6b624c8fac03fdccf96d4f1951be14487b083e"
R2_ROOT = "TradeLab_Stage25_Private_Phone_ARM64/"


def pin(data):
    return hashlib.sha256(data).hexdigest()


def staged_engine(repo):
    # Read staged Git blobs, not unstaged changes and never a fixture from Git.
    tree = subprocess.check_output(["git", "write-tree"], cwd=repo, text=True).strip()
    tracked = subprocess.check_output(["git", "ls-files", "-z", "--", "quant_lab/"], cwd=repo)
    eligible = set(tracked.decode().split("\0"))
    pending = ["pine_replay_segment_acceptance.py", "replay_lab/native_tape.c", "ahv10_native_extension.pine",
               "runtime_probe/__init__.py", "runtime_probe/contract.py"]
    captured = {}
    while pending:
        name = pending.pop()
        key = "engine/" + name
        if key in captured:
            continue
        rel = "quant_lab/" + name
        if not _relative_allowed(key) or rel not in eligible:
            raise ValueError("unsupported source closure: " + name)
        raw = subprocess.check_output(["git", "show", ":" + rel], cwd=repo)
        captured[key] = raw
        if name.endswith(".py"):
            for node in ast.walk(ast.parse(raw, filename=name)):
                if isinstance(node, ast.Import):
                    found = [a.name.split(".")[0] for a in node.names]
                elif isinstance(node, ast.ImportFrom) and node.level == 0 and node.module:
                    found = [node.module.split(".")[0]]
                else:
                    continue
                for mod in found:
                    candidate = mod + ".py"
                    if "quant_lab/" + candidate in eligible:
                        pending.append(candidate)
    if any(os.path.isabs(name) for name in captured):
        raise ValueError("absolute source member")
    return tree, captured


def main():
    import json
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--repo", type=Path, required=True)
    p.add_argument("--r2", type=Path, required=True)
    p.add_argument("--oracles", type=Path, required=True, nargs=4)
    p.add_argument("--output", type=Path, required=True)
    args = p.parse_args()
    here = Path(__file__).parent.resolve()
    tree, files = staged_engine(args.repo)
    if pin(args.r2.read_bytes()) != R2_PIN:
        raise ValueError("R2 SHA-256 mismatch")
    with zipfile.ZipFile(args.r2) as r2:
        for name in PRIVATE:
            if not name.startswith("private/oracle"):
                files[name] = r2.read(R2_ROOT + name)
        for name in ("America/New_York", "Etc/UTC", "UTC"):
            rel = "engine/_tz/" + name
            files[rel] = r2.read(R2_ROOT + rel)
    for n, path in enumerate(args.oracles, 1):
        files[f"private/oracle{n}.json"] = path.read_bytes()
    manifest = (json.dumps({"schema": 1, "git_tree": tree, "r2_archive_sha256": R2_PIN,
                            "files": {name: pin(raw) for name, raw in files.items()}},
                           indent=2, sort_keys=True) + "\n").encode("ascii")
    root = "TradeLab_Stage28_Private_Replay/"
    content = dict(files)
    content["manifest.json"] = manifest
    for name in ("termux_private_replay.py", "TERMUX_PRIVATE_REPLAY_AR.md"):
        content[name] = (here / name).read_bytes()
    sibling = here / "termux_native_tape.py"
    if not sibling.is_file():  # independent worktree; use reviewed tracked helper if unstaged here
        sibling = args.repo / "quant_lab/replay_lab/termux_native_tape.py"
    content["termux_native_tape.py"] = sibling.read_bytes()
    fd = os.open(args.output, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600)
    with os.fdopen(fd, "wb") as out, zipfile.ZipFile(out, "w") as archive:
        for name, raw in sorted(content.items()):
            item = zipfile.ZipInfo(root + name, date_time=(1980, 1, 1, 0, 0, 0))
            item.external_attr = 0o100600 << 16
            archive.writestr(item, raw, compress_type=zipfile.ZIP_DEFLATED, compresslevel=7)
    print(json.dumps({"archive_sha256": pin(args.output.read_bytes()), "manifest_sha256": pin(manifest),
                      "manifested_members": len(files), "git_tree": tree, "archive_bytes": args.output.stat().st_size},
                     sort_keys=True))


if __name__ == "__main__":
    main()
