"""Assemble a sealed ARM64 qualification deck offline; never starts Replay."""
from __future__ import annotations

import argparse
import hashlib
import io
import json
import os
from pathlib import Path
import re
import stat
import zipfile

from repackage_verified_termux_replay import BOOTSTRAP, COLD_QA_ROOT, R2_PIN, read_verified_input
from termux_private_replay import PRIVATE, _relative_allowed

# The capsules cannot supply frozen references. Those always come from the separately
# pinned Stage28 archive in the owner's possession.
PUBLIC_ROOT = "Stage44_Source_Review/"
MANUAL = "TERMUX_PRIVATE_REPLAY_AR.md"
VERIFY = "verify_termux_private_replay.py"
PUBLIC_FILES = {*BOOTSTRAP, MANUAL, VERIFY}
CAPSULE_LIMIT = 4 << 20
CONTENTS_LIMIT = 24 << 20

def _json(value):
    return (json.dumps(value, indent=2, sort_keys=True, ensure_ascii=True) + "\n").encode("ascii")

def _pin(data):
    return hashlib.sha256(data).hexdigest()

def _read(path, limit):
    with os.fdopen(os.open(path, os.O_RDONLY | os.O_NONBLOCK | os.O_NOFOLLOW), "rb") as f:
        ref = os.fstat(f.fileno())
        if not stat.S_ISREG(ref.st_mode) or not 0 < ref.st_size <= limit:
            raise ValueError("Unexpected input size or file type")
        raw = f.read(limit + 1)
    if len(raw) != ref.st_size:
        raise ValueError("Input changed during read")
    return raw

def read_capsule(path, pinned):
    if not re.fullmatch(r"[0-9a-f]{64}", pinned):
        raise ValueError("Expected separately delivered source capsule SHA-256")
    raw = _read(path, CAPSULE_LIMIT)
    if _pin(raw) != pinned:
        raise ValueError("Source capsule SHA-256 mismatch")
    with zipfile.ZipFile(io.BytesIO(raw)) as package:
        members = package.infolist()
        if not 30 <= len(members) <= 205 or len({m.filename for m in members}) != len(members):
            raise ValueError("Invalid capsule inventory")
        if sum(m.file_size for m in members) > CONTENTS_LIMIT:
            raise ValueError("Oversized capsule content")
        names = {}
        for member in members:
            if not member.filename.startswith(PUBLIC_ROOT):
                raise ValueError("Unexpected capsule directory")
            name = member.filename[len(PUBLIC_ROOT):]
            mode = member.external_attr >> 16
            if (member.is_dir() or (mode and not stat.S_ISREG(mode))
                    or not (name in PUBLIC_FILES | {"source-manifest.json"}
                            or (name.startswith("engine/") and _relative_allowed(name)
                                and not name.startswith("engine/_tz/")))):
                raise ValueError("Unexpected capsule member")
            names[name] = package.read(member)
    tagged = json.loads(names.pop("source-manifest.json"))
    if (set(tagged) != {"schema", "commit", "git_tree", "members"} or tagged["schema"] != 1
            or any(not re.fullmatch(r"[0-9a-f]{40}", tagged[key]) for key in ("commit", "git_tree"))
            or not PUBLIC_FILES <= names.keys()
            or tagged["members"] != {key: _pin(value) for key, value in names.items()}):
        raise ValueError("Source capsule manifest mismatch")
    return tagged, names

def assemble(capsule, capsule_sha, old, output, expected_manifest=None):
    tagged, code = read_capsule(capsule, capsule_sha)
    original = read_verified_input(old)
    if not PRIVATE <= original.keys() or original.keys() & code.keys():
        raise ValueError("Unapproved frozen input inventory")
    files = original | code
    manifest = _json({"schema": 1, "git_tree": tagged["git_tree"], "r2_archive_sha256": R2_PIN,
                      "files": {key: _pin(raw) for key, raw in files.items() if key not in PUBLIC_FILES}})
    manifest_pin = _pin(manifest)
    if expected_manifest is not None and expected_manifest != manifest_pin:
        raise ValueError("Assembled manifest does not match reviewed manifest")
    files["manifest.json"] = manifest
    # ZIP_STORED deliberately avoids platform-specific zlib output then the
    # whole archived bytes (including the two executable launchers) can be pinned.
    fd = os.open(output, os.O_CREAT | os.O_EXCL | os.O_WRONLY | os.O_NOFOLLOW, 0o600)
    try:
        with os.fdopen(fd, "wb") as raw:
            with zipfile.ZipFile(raw, "w") as out:
                for name, data in sorted(files.items()):
                    item = zipfile.ZipInfo(COLD_QA_ROOT + name, date_time=(1980, 1, 1, 0, 0, 0))
                    item.create_system = 3
                    item.external_attr = 0o100600 << 16
                    out.writestr(item, data)
            raw.flush()
            os.fsync(raw.fileno())
        result = {"archive_sha256": _pin(_read(output, CONTENTS_LIMIT)),
                  "manifest_sha256": manifest_pin, "source_commit": tagged["commit"],
                  "git_tree": tagged["git_tree"], "member_count": len(files),
                  "frozen_members": len(original), "replay_executed": False}
    except BaseException:
        output.unlink()
        raise
    return result

def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--source-capsule", type=Path, required=True)
    p.add_argument("--capsule-sha256", required=True)
    p.add_argument("--original-stage28", type=Path, required=True)
    p.add_argument("--output", type=Path, required=True)
    p.add_argument("--manifest-sha256")
    a = p.parse_args()
    os.umask(0o077)
    print(json.dumps(assemble(a.source_capsule, a.capsule_sha256, a.original_stage28,
                              a.output, a.manifest_sha256), sort_keys=True, indent=2))

if __name__ == "__main__":
    main()
