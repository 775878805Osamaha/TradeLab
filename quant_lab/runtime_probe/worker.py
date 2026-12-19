"""Private stdio worker. No HTTP endpoints, sessions or external connections."""
import json
import os
import resource
import sys

from .contract import MAX_MESSAGE, VERSION, encode, execute


def unique_object(pairs):
    obj = {}
    for key, value in pairs:
        if key in obj:
            raise ValueError("duplicate field")
        obj[key] = value
    return obj


def _vm_peak_kib():
    with open("/proc/self/status", "rt", encoding="ascii") as proc:
        for line in proc:
            if line.startswith("VmHWM:"):
                _, quantity, unit = line.split()
                if unit == "kB":
                    return int(quantity)
    raise RuntimeError("Linux worker VmHWM measurement unavailable")


def main():
    measured = os.environ.get("TRADELAB_RESOURCE_PEAK") == "1"
    while True:
        line = sys.stdin.buffer.readline(MAX_MESSAGE + 2)
        if not line:
            return 0
        if len(line) > MAX_MESSAGE + 1 or not line.endswith(b"\n"):
            print('{"version":1,"ok":false,"error":{"phase":"decode","message":"invalid frame length"}}',
                  flush=True)
            return 1
        try:
            request = json.loads(line, object_pairs_hook=unique_object)
            result = execute(request, cache_program=True)
        except (ValueError, RecursionError):
            result = {"version": VERSION, "ok": False,
                      "error": {"phase": "decode", "message": "invalid JSON request"}}
        if result["ok"]:
            result["host_peak_rss_kib"] = resource.getrusage(resource.RUSAGE_SELF).ru_maxrss
        payload = encode(result)
        if measured:
            # This worker mode is single-request. Sample the kernel peak
            # after allocating the full frame; avoid allocating a second frame.
            peak = _vm_peak_kib()
            sys.stdout.buffer.write(memoryview(payload)[:-1])
            sys.stdout.buffer.write(f',"host_vm_peak_rss_kib":{peak}}}\n'.encode("ascii"))
        else:
            sys.stdout.buffer.write(payload + b"\n")
        sys.stdout.buffer.flush()


if __name__ == "__main__":
    raise SystemExit(main())
