"""Explicit Linux experiment: accelerate only tape decoding in the seek harness."""
import argparse
import importlib.util
from pathlib import Path
from runpy import run_module
import sys
import sysconfig

from pine_replay_checkpoint_codec import CheckpointError, check_cancelled
import pine_replay_checkpoint_segments as segments


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--memoize-reference-tokens",action="store_true",
                   help="share temporary ref tokens within each authenticated tape")
    p.add_argument("trusted_build",type=Path,help="owner-run local build_native_tape.py output")
    p.add_argument("seek_args",nargs=argparse.REMAINDER)
    args=p.parse_args()
    forwarded=args.seek_args
    if not forwarded:
        p.error("supply the ordinary seek arguments after the build directory")
    build=args.trusted_build.resolve(strict=True)
    path=build/("_tradelab_replay_tape"+sysconfig.get_config_var("EXT_SUFFIX"))
    if path.is_symlink() or not path.is_file():
        p.error("exact trusted local native-tape binary not found")
    spec=importlib.util.spec_from_file_location("_tradelab_replay_tape",path)
    native=importlib.util.module_from_spec(spec)
    spec.loader.exec_module(native)
    old=segments.decode_binary
    decode_tape=(native.decode_graph_tape if args.memoize_reference_tokens else native.decode)

    def decode(raw,*,cancelled=None):
        # The existing authenticated delta decoder may return bytearray;
        # C never borrows writable storage across a cancellation callback.
        immutable=raw if type(raw) is bytes else bytes(raw)
        return decode_tape(immutable,CheckpointError,
                             None if cancelled is None else lambda:check_cancelled(cancelled))

    segments.decode_binary=decode
    try:
        sys.argv=[sys.argv[0],"seek",*forwarded]
        run_module("pine_replay_segment_acceptance",run_name="__main__")
    finally:
        segments.decode_binary=old


if __name__=="__main__":
    main()
