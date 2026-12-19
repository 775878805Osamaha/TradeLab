"""Export a code-only ARM64 review capsule from an exact checked-in Git tree."""
import argparse
from pathlib import Path
import subprocess
import zipfile

from assemble_arm64_owner_review import PUBLIC_FILES, PUBLIC_ROOT, _json, _pin
from package_termux_private_replay import staged_engine

EXTRA_ENGINE = (
    "pine_replay_tail_profile.py",
    "pine_broker_snapshot_experiment.py",
    "replay_lab/native_broker_snapshot.c",
    "pine_ta_extrema_experiment.py",
    "replay_lab/native_ta_extrema.c",
    "pine_scalar_experiment.py",
    "replay_lab/native_pine_scalar.c",
    "replay_lab/native_graph_bind.c",
)

def build(repo, commit, output):
    def git(*args):
        return subprocess.check_output(["git", *args], cwd=repo)
    resolved = git("rev-parse", "--verify", commit + "^{commit}").decode().strip()
    tree, files = staged_engine(repo)
    if tree != git("rev-parse", resolved + "^{tree}").decode().strip():
        raise ValueError("The Git index must equal the reviewed commit")
    for name in EXTRA_ENGINE:
        files["engine/" + name] = git("show", f"{resolved}:quant_lab/{name}")
    for name in PUBLIC_FILES:
        files[name] = git("show", f"{resolved}:quant_lab/replay_lab/{name}")
    files["source-manifest.json"] = _json({
        "schema": 1, "commit": resolved, "git_tree": tree,
        "members": {k: _pin(v) for k, v in files.items()},
    })
    with zipfile.ZipFile(output, "x") as out:
        for name, data in sorted(files.items()):
            item = zipfile.ZipInfo(PUBLIC_ROOT + name, date_time=(1980, 1, 1, 0, 0, 0))
            item.create_system = 3
            item.external_attr = 0o100600 << 16
            out.writestr(item, data, compress_type=zipfile.ZIP_DEFLATED, compresslevel=7)
    return _pin(output.read_bytes())

if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo", type=Path, required=True)
    parser.add_argument("--commit", required=True)
    parser.add_argument("--output", type=Path, required=True)
    a = parser.parse_args()
    print(build(a.repo, a.commit, a.output))
