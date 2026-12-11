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



def new_replay():
    import sys
    if sys.platform == "android":
        from .android_preview_replay import android_replay
        return android_replay()
    # The SDK-only Linux smoke keeps the independent no-disk test path.
    from .replay_worker import ReplayProtocol
    return ReplayProtocol()


def handle_replay(protocol, payload, cancelled):
    try:
        request = json.loads(payload, object_pairs_hook=unique_object)
    except (UnicodeError, ValueError, RecursionError):
        return encode({"version": VERSION, "ok": False,
                       "generation": protocol.generation,
                       "error": {"phase": "decode", "message": "invalid JSON request"}})
    return encode(protocol.handle(request, cancelled=cancelled))
