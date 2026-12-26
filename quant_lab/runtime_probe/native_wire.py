"""JSON body adapter used by the local C ABI, without socket or file I/O."""
import json

from .contract import VERSION, encode, execute
from .worker import unique_object


def handle(payload, cancelled):
    try:
        request = json.loads(payload, object_pairs_hook=unique_object)
    except (UnicodeError, ValueError, RecursionError):
        return encode({"version": VERSION, "ok": False,
                       "error": {"phase": "decode", "message": "invalid JSON request"}})
    return encode(execute(request, cancelled=cancelled, cache_program=True))



def new_replay_checked():
    """C ABI bootstrap: one protocol or a bounded stage code, no raw exception."""
    import sys
    if sys.platform == "android":
        from .android_preview_replay import AndroidReplayBootstrapError, android_replay
        try:
            return android_replay(), 0
        except AndroidReplayBootstrapError as error:
            return None, int(error.stage)
    # The SDK-only Linux smoke keeps the independent no-disk test path.
    from .replay_worker import ReplayProtocol
    return ReplayProtocol(), 0


def handle_replay(protocol, payload, cancelled, progress=None, pause_requested=None):
    try:
        request = json.loads(payload, object_pairs_hook=unique_object)
    except (UnicodeError, ValueError, RecursionError):
        return encode({"version": VERSION, "ok": False,
                       "generation": protocol.generation,
                       "error": {"phase": "decode", "message": "invalid JSON request"}})
    control = ({"pause_requested": pause_requested}
               if pause_requested is not None and type(request) is dict
               and request.get("command") == "deep_backtest_run" else {})
    return encode(protocol.handle(request, cancelled=cancelled, progress=progress, **control))
