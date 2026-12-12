"""Private host-only opt-in: CPython Replay worker, authenticated plain C tape."""
import argparse
import importlib.util
import json
from pathlib import Path
import sysconfig

from pine_replay_checkpoint_codec import CheckpointError, check_cancelled
from pine_replay_checkpoint_segments import ReplayCheckpointSegmentStore
import pine_replay_checkpoint_segments as segments
from runtime_probe.replay_worker import ReplayProtocol, _serve


def run(build, directory, span, *, witness=False):
    if type(span) is not int or not 1 <= span <= 100_000:
        raise ValueError("invalid trusted pack span")
    build = build.resolve(strict=True)
    target = build / ("_tradelab_replay_tape" + sysconfig.get_config_var("EXT_SUFFIX"))
    if target.is_symlink() or not target.is_file():
        raise ValueError("explicit native tape build unavailable")
    spec = importlib.util.spec_from_file_location("_tradelab_replay_tape", target)
    tape = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(tape)
    previous = segments.decode_binary
    wrote_witness = False

    def checked_plain(raw, *, cancelled=None):
        nonlocal wrote_witness
        immutable = raw if type(raw) is bytes else bytes(raw)
        graph = tape.decode(immutable, CheckpointError,
                            None if cancelled is None else lambda: check_cancelled(cancelled))
        if witness and not wrote_witness:
            # CI-only proof that a typed authenticated record reached and
            # returned through C. No decoded state or seal enters this file.
            p = directory / "plain-native-tape-witness.json"
            with p.open("x", encoding="ascii") as f:
                json.dump({"plain_native_tape_called": True, "memo_tokens": False}, f)
                f.write("\n")
            wrote_witness = True
        return graph

    segments.decode_binary = checked_plain
    try:
        with ReplayCheckpointSegmentStore(directory, segment_span=span,
                                          binary_payload=True, use_delta=True,
                                          compact_binary_delta=True) as store:
            return _serve(ReplayProtocol(checkpoint_store=store))
    finally:
        segments.decode_binary = previous


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("trusted_build", type=Path)
    p.add_argument("private_directory", type=Path)
    p.add_argument("--span", type=int, required=True)
    p.add_argument("--witness", action="store_true", help="one scoped CI proof only")
    a = p.parse_args()
    return run(a.trusted_build, a.private_directory.resolve(strict=True),
               a.span, witness=a.witness)


if __name__ == "__main__":
    raise SystemExit(main())
