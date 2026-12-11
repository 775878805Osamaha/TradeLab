"""Application-private Android lab Replay. Only the signed host chooses its store."""
from pathlib import Path
import sys

from pine_replay_checkpoint_codec import CheckpointError, check_cancelled
from pine_replay_checkpoint_segments import ReplayCheckpointSegmentStore
from .replay_worker import ReplayProtocol


class PreviewReplayProtocol(ReplayProtocol):
    def __init__(self, directory):
        # At most 4096 closed chart rows in this UI; span is independent of
        # target selection and resource limits remain the established defaults.
        self._preview_store = None
        store = ReplayCheckpointSegmentStore(directory, segment_span=172,
                                             binary_payload=True, compact_binary_delta=True)
        self._preview_store = store
        super().__init__(checkpoint_store=store)

    def _open(self, req):
        rows = req["series"].get("rows") if type(req["series"]) is dict else None
        if type(rows) is not list or not 1 <= len(rows) <= 4096:
            raise ValueError("Android Preview Replay accepts at most 4096 closed bars")
        super()._open(req)
        route = self.session._provenance_digest(None)
        self._index_authorization = (route, self.session.length)

    def _index_targets(self, targets):
        targets = super()._index_targets(targets)
        # Mirror the local UI bound at the signed host boundary.
        if not 1 <= len(targets) <= 16:
            raise ValueError("Android Preview index accepts 1–16 targets")
        return targets

    def __del__(self):
        if self._preview_store is not None:
            self._preview_store.close()


def android_replay():
    if sys.platform != "android":
        raise RuntimeError("The signed Android host is required")
    # Native modules are symlinked by the signed Kotlin host to its own
    # package-installed ELF objects, never selected by scripts or market data.
    import _tradelab_replay_tape as tape
    import _tl_checkpoint_bind as binding
    import pine_replay_checkpoint_codec as codec
    import pine_replay_checkpoint_segments as segments

    def decode(raw, *, cancelled=None):
        checker = None if cancelled is None else lambda: check_cancelled(cancelled)
        return tape.decode(raw if type(raw) is bytes else bytes(raw), CheckpointError, checker)

    codec._native_bind_prevalidated = binding.bind
    segments.decode_binary = decode
    root = Path(__file__).resolve(strict=True).parents[3]
    directory = root / "replay-packs"
    directory.mkdir(mode=0o700, exist_ok=True)
    return PreviewReplayProtocol(directory)
