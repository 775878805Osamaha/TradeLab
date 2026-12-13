"""Application-private Android lab Replay. Only the signed host chooses its store."""
from enum import IntEnum
from pathlib import Path
import sys

from pine_replay_checkpoint_codec import CheckpointError, check_cancelled
from pine_replay_checkpoint_segments import ReplayCheckpointSegmentStore
from pine_replay_session import ReplayCancelled
from .contract import MAX_MESSAGE, encode, require
from .replay_worker import ReplayProtocol


class PreviewReplayProtocol(ReplayProtocol):
    def __init__(self, directory, *, history_provider=None, public_factory=None):
        # At most 4096 closed chart rows in this UI; span is independent of
        # target selection and resource limits remain the established defaults.
        self._preview_store = None
        self._public_factory = public_factory
        self._public_windows = None
        store = ReplayCheckpointSegmentStore(directory, segment_span=172,
                                             binary_payload=True, compact_binary_delta=True)
        self._preview_store = store
        super().__init__(checkpoint_store=store, history_provider=history_provider)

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

    def handle(self, request, *, cancelled=None, progress=None):
        if type(request) is not dict or request.get("command") != "public_history_window":
            return super().handle(request, cancelled=cancelled, progress=progress)

        def check():
            if cancelled is not None and cancelled():
                raise ReplayCancelled("Replay command cancelled")

        try:
            require(request.keys() == {"version", "command", "generation", "scope"}
                    and type(request["version"]) is int and request["version"] == 1
                    and type(request["generation"]) is int and request["generation"] == self.generation
                    and self.generation == 0 and self.session is None,
                    "invalid public history command")
            require(self._public_factory is not None, "public Android history unavailable")
            check()
            if self._public_windows is None:
                self._public_windows = self._public_factory()
            window = self._public_windows.execute(request["scope"], check_cancelled=check)
            result = {"version": 1, "ok": True, "generation": 0,
                      "cursor": None, "length": None, "running": False, "public_window": window}
            require(len(encode(result)) <= MAX_MESSAGE, "public history response exceeds wire limit")
            check()
            return result
        except (OSError, ValueError, OverflowError, RuntimeError, ImportError) as error:
            if self._public_windows is not None:
                self._public_windows.close()
            status = ("cancelled" if isinstance(error, ReplayCancelled) else
                      "busy" if str(error) == "history_public_busy" else "unavailable")
            return {"version": 1, "ok": False, "generation": self.generation,
                    "cursor": None, "error": {"type": "PublicHistoryUnavailable", "message": status}}

    def __del__(self):
        if self._public_windows is not None:
            self._public_windows.close()
        if self._preview_store is not None:
            self._preview_store.close()


class AndroidReplayBootstrapStage(IntEnum):
    # Must agree with the closed diagnostic status vocabulary in native.h.
    NATIVE_IMPORT = 5
    PRIVATE_DIRECTORY = 6
    CHECKPOINT_STORE = 7


class AndroidReplayBootstrapError(RuntimeError):
    def __init__(self, stage):
        self.stage = stage
        super().__init__("Android Replay bootstrap failed")


def _native_bindings():
    import _tradelab_replay_tape as tape
    import _tl_checkpoint_bind as binding
    import pine_replay_checkpoint_codec as codec
    import pine_replay_checkpoint_segments as segments

    def decode(raw, *, cancelled=None):
        checker = None if cancelled is None else lambda: check_cancelled(cancelled)
        return tape.decode(raw if type(raw) is bytes else bytes(raw), CheckpointError, checker)

    if not callable(tape.decode) or not callable(binding.bind):
        raise ImportError("missing Android Replay extension ABI")
    return codec, segments, binding.bind, decode


def _private_directory():
    root = Path(__file__).resolve(strict=True).parents[3]
    directory = root / "replay-packs"
    directory.mkdir(mode=0o700, exist_ok=True)
    return directory


def _approved_history(root):
    # The fixed app-private directory can only be published after Android's
    # checked-in public key verifies the independent owner signature.
    # Recheck the private archive and pinned HMAC at each requested lease.
    directory = root / "trusted-history-v1"
    try:
        with Path(__file__).with_name("tl_history_owner_sha256").open("rb") as stream:
            anchor = stream.read(33)
        if len(anchor) != 32:
            return None
        with (directory / "approved.meta").open("rb") as stream:
            raw = stream.read(1058)
        if not 33 < len(raw) <= 1057 or raw[-33] != 10 or raw[-32:] != anchor:
            return None
        magic, symbol, timeframe, closed, mintick, pin, key, _, size = raw[:-33].decode("ascii").split("\n")
        if magic != "TLANDROID1" or symbol not in {"BTCUSDT", "ETHUSDT"}:
            return None
        archive = directory / "archive.tlh"
        if archive.stat().st_size != int(size):
            return None
        from history_engine.preview import PreviewHistory
        from history_engine.schema import SeriesKey
        return PreviewHistory.from_sealed(archive, secret=bytes.fromhex(key),
            series=SeriesKey("binance", symbol, int(timeframe)), manifest_sha256=pin,
            closed_at_ms=int(closed), symbol_mintick=mintick)
    except (OSError, ValueError, ImportError, RuntimeError):
        # Preserve ordinary Replay and never provide unverified history.
        return None


def _public_windows(directory):
    from history_engine.android_public import AndroidPublicWindows
    return AndroidPublicWindows(directory)


def android_replay():
    if sys.platform != "android":
        raise RuntimeError("The signed Android host is required")
    # The signed Kotlin host symlinks only its packaged ELF extensions. This
    # path and its store are fixed, never set by a market input or script.
    try:
        codec, segments, bind, decode = _native_bindings()
    except Exception:
        raise AndroidReplayBootstrapError(AndroidReplayBootstrapStage.NATIVE_IMPORT) from None
    try:
        directory = _private_directory()
    except Exception:
        raise AndroidReplayBootstrapError(AndroidReplayBootstrapStage.PRIVATE_DIRECTORY) from None
    try:
        protocol = PreviewReplayProtocol(directory, history_provider=_approved_history(directory.parent),
                                         public_factory=lambda: _public_windows(directory.parent))
    except Exception:
        raise AndroidReplayBootstrapError(AndroidReplayBootstrapStage.CHECKPOINT_STORE) from None
    # Commit the hooks only once all admission checks have succeeded. A
    # rejected store must not alter native bindings for existing sessions.
    codec._native_bind_prevalidated = bind
    segments.decode_binary = decode
    return protocol
