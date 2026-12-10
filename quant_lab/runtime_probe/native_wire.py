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
