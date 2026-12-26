"""Create a new owner-only Replay deck with frozen inputs from the verified Final deck."""
import argparse
import json
import os
import stat
from pathlib import Path
import zipfile

from package_termux_private_replay import R2_PIN, pin, staged_engine
from termux_private_replay import PRIVATE

BASE_ARCHIVE = "be56711231049d6532c3fc1ebd1c596954f2779f328f26f29538c74118873b7d"
BASE_MANIFEST = "4b65be894a5ec31dd880eeedce2e56cc599a738c10f89bf6d5d4bce995d9b05e"
BASE_ROOT = "TradeLab_Stage28_Private_Replay/"
NEW_ROOT = "TradeLab_Stage29_ARM64_Optimized/"
STAGE30_ROOT = "TradeLab_Stage30_ARM64_Optimized/"
COLD_QA_ROOT = "TradeLab_ARM64_Original_Replay_Cold_QA/"
TIMEZONES = {f"engine/_tz/{name}" for name in ("America/New_York", "Etc/UTC", "UTC")}
BOOTSTRAP = ("termux_private_replay.py", "termux_native_tape.py")


def read_verified_input(path):
    with os.fdopen(os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK), "rb") as f:
        info = os.fstat(f.fileno())
        if not stat.S_ISREG(info.st_mode) or not 0 < info.st_size <= 4 << 20:
            raise ValueError("Expected a small regular Stage28 archive")
        source = f.read((4 << 20) + 1)
    if len(source) > 4 << 20 or pin(source) != BASE_ARCHIVE:
        raise ValueError("Expected the exact verified Stage28 Final ZIP")
    from io import BytesIO
    with zipfile.ZipFile(BytesIO(source)) as original:
        names = original.namelist()
        if len(names) != len(set(names)):
            raise ValueError("Duplicate members in the original deck")
        raw = original.read(BASE_ROOT + "manifest.json")
        if pin(raw) != BASE_MANIFEST:
            raise ValueError("Original deck manifest mismatch")
        meta = json.loads(raw)
        if meta.get("r2_archive_sha256") != R2_PIN:
            raise ValueError("Original R2 lineage mismatch")
        frozen = {key: original.read(BASE_ROOT + key) for key in PRIVATE | TIMEZONES}
        if any(pin(raw) != meta["files"][name] for name, raw in frozen.items()):
            raise ValueError("Frozen input hash mismatch")
    return frozen


def make_deck(repo, source, output, *, stage30=False, cold_qa=False):
    if stage30 and cold_qa:
        raise ValueError("Choose exactly one output deck generation")
    frozen = read_verified_input(source)
    tree, engine = staged_engine(repo)
    import subprocess
    binder = "engine/replay_lab/native_graph_bind.c"
    engine[binder] = subprocess.check_output(
        ["git", "show", ":quant_lab/replay_lab/native_graph_bind.c"], cwd=repo)
    if stage30 or cold_qa:
        engine["engine/pine_replay_tail_profile.py"] = subprocess.check_output(
            ["git", "show", ":quant_lab/pine_replay_tail_profile.py"], cwd=repo)
    if cold_qa:
        for rel in ("pine_broker_snapshot_experiment.py", "replay_lab/native_broker_snapshot.c",
                    "pine_ta_extrema_experiment.py", "replay_lab/native_ta_extrema.c",
                    "pine_scalar_experiment.py", "replay_lab/native_pine_scalar.c"):
            engine["engine/" + rel] = subprocess.check_output(
                ["git", "show", f":quant_lab/{rel}"], cwd=repo)
    if engine.keys() & frozen.keys():
        raise ValueError("Engine overlaps frozen data")
    files = engine | frozen
    manifest = (json.dumps({"schema": 1, "git_tree": tree, "r2_archive_sha256": R2_PIN,
                           "files": {key: pin(raw) for key, raw in files.items()}},
                          sort_keys=True, indent=2) + "\n").encode("ascii")
    files["manifest.json"] = manifest
    for name in BOOTSTRAP:
        files[name] = (subprocess.check_output(
            ["git", "show", f":quant_lab/replay_lab/{name}"], cwd=repo)
            if cold_qa else (Path(__file__).resolve().parent / name).read_bytes())
    if cold_qa:
        files["TERMUX_PRIVATE_REPLAY_AR.md"] = subprocess.check_output(
            ["git", "show", ":quant_lab/replay_lab/TERMUX_PRIVATE_REPLAY_AR.md"], cwd=repo)
    root = COLD_QA_ROOT if cold_qa else STAGE30_ROOT if stage30 else NEW_ROOT
    fd = os.open(output, os.O_CREAT | os.O_EXCL | os.O_WRONLY | os.O_NOFOLLOW, 0o600)
    with os.fdopen(fd, "wb") as out, zipfile.ZipFile(out, "w") as archive:
        for name, data in sorted(files.items()):
            item = zipfile.ZipInfo(root + name, date_time=(1980, 1, 1, 0, 0, 0))
            item.external_attr = 0o100600 << 16
            archive.writestr(item, data, compress_type=zipfile.ZIP_DEFLATED, compresslevel=7)
    return {"git_tree": tree, "manifest_sha256": pin(manifest),
            "archive_sha256": pin(output.read_bytes()), "archive_bytes": output.stat().st_size,
            "frozen_input_count": len(frozen)}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    for arg in ("repo", "source", "output"):
        parser.add_argument("--" + arg, type=Path, required=True)
    edition = parser.add_mutually_exclusive_group()
    edition.add_argument("--stage30", action="store_true")
    edition.add_argument("--cold-qa", action="store_true", help="isolated cold and indexed ARM64 qualification")
    a = parser.parse_args()
    print(json.dumps(make_deck(a.repo, a.source, a.output, stage30=a.stage30, cold_qa=a.cold_qa), indent=2))
