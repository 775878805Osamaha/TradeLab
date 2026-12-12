"""Fixed Linux-only diagnostic child. Never a Pine or application wire route."""
import ctypes
import hashlib
from io import BytesIO
import json
import os
import resource
import signal
import stat
import sys

RESPONSE_BYTES = 4096
HISTORICAL_DIGEST = "c67afa2c23f5a6d92d0a8d2f2c432493666081a4c8c31e89787702af01a07c04"
ARCHIVED_DIGEST = "ed5c38df1996c3a5bb574af35d8c1db45c127441910b606ee09c9376bdbbc160"
MARKET_SHA = "8963a3097c5cf562937809bfbe9a10212c49b8f1962a3f40ac25eeadf7e32fab"
HISTORICAL_REFERENCE_SHA = "74d70162bbcad5207728ba20a3c0f93983931a0d8af29e3ce800651d8645a46d"
ARCHIVE_SHA = "584c1e5015d99aad450409ff3413b905927423e9ec03657ffc3f92cf1a12971c"
SUPPLEMENT_SHA = "69ec084f9a38065d40d16993eb1161272788cdc67c70d9b866c4b854a743666b"


def _pin(directory, *, name, bound, expected):
    """Bound file memory and verify immutable bytes before handing them to readers."""
    fd = os.open(name, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=directory)
    with os.fdopen(fd, "rb") as stream:
        info = os.fstat(stream.fileno())
        if not stat.S_ISREG(info.st_mode) or not 0 < info.st_size <= bound:
            raise ValueError("invalid private fixture")
        raw = stream.read(bound + 1)
    if len(raw) != info.st_size or hashlib.sha256(raw).hexdigest() != expected:
        raise ValueError("private fixture mismatch")
    return raw


class _PinnedArchive(BytesIO):
    def read_bytes(self):
        return self.getvalue()


def _compute(directory, case):
    if case == "historical":
        from ict_historical_stage13 import run
        from pine_graph import MAX_PERSISTENT_CELLS

        market = _pin(directory, name="ict-market.csv", bound=4 * 1024**2,
                      expected=MARKET_SHA)
        events = _pin(directory, name="forever-events.csv", bound=128 * 1024,
                      expected=HISTORICAL_REFERENCE_SHA)
        receipt = run(market, events, "forever", graph_cell_budget=MAX_PERSISTENT_CELLS,
                      graph_journal=True, compact_storage=True)
        if (not receipt["passed"] or receipt["exact"] != 180 or
                receipt["local_event_sha256"] != HISTORICAL_DIGEST):
            raise ValueError("historical reference mismatch")
        peak = receipt["persistent_graph"]["peak_committed"]
        return dict(executed=receipt["committed_bars"], matched=receipt["exact"],
                    digest=receipt["local_event_sha256"], cells=peak["cells"],
                    references=peak["references"])
    if case == "archived":
        from ict_forever_acceptance_stage12 import run

        reference = _PinnedArchive(_pin(directory, name="forever-reference.zip",
                                       bound=256 * 1024, expected=ARCHIVE_SHA))
        supplement = _PinnedArchive(_pin(directory, name="forever-supplement.zip",
                                        bound=512 * 1024, expected=SUPPLEMENT_SHA))
        receipt = run(reference, supplement, graph_journal=True)
        if (not receipt["ordered_match"] or receipt["matched_events"] != 157 or
                receipt["local_log_sha256"] != ARCHIVED_DIGEST):
            raise ValueError("archived reference mismatch")
        return dict(executed=receipt["executed"], matched=receipt["matched_events"],
                    digest=receipt["local_log_sha256"])
    raise ValueError("invalid case")


def _arm(expected_parent, cpu):
    # Set before private inputs, native imports or lengthy work. Keep this
    # child bound to the particular supervisor that requested it.
    libc = ctypes.CDLL(None, use_errno=True)
    ulong = ctypes.c_ulong
    if libc.prctl(1, ulong(signal.SIGKILL), ulong(0), ulong(0), ulong(0)):
        raise OSError(ctypes.get_errno(), "parent-death protection unavailable")
    if os.getppid() != expected_parent:
        raise RuntimeError("supervisor no longer present")
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    resource.setrlimit(resource.RLIMIT_CPU, (cpu, cpu + 1))
    resource.setrlimit(resource.RLIMIT_FSIZE, (1024**2, 1024**2))
    signal.signal(signal.SIGXCPU, signal.SIG_DFL)


def _peak():
    with open("/proc/self/status", encoding="ascii") as stream:
        line = next(row for row in stream if row.startswith("VmHWM:"))
    label, size, unit = line.split()
    if label != "VmHWM:" or unit != "kB" or int(size) <= 0:
        raise ValueError("invalid post-exec RSS peak")
    return int(size) * 1024


def main():
    try:
        case, directory, parent, cpu, generation = sys.argv[1:]
        _arm(int(parent), int(cpu))
        with os.fdopen(1, "wb", closefd=False) as output:
            result = _compute(int(directory), case)
            # Publish one small verified envelope, never streaming partial
            # private rows, summaries, or Python exceptions to the supervisor.
            envelope = dict(generation=int(generation), case=case, result=result,
                            peak_rss_bytes=_peak())
            output.write(json.dumps(envelope, sort_keys=True, allow_nan=False).encode("ascii") + b"\n")
    except Exception:
        raise SystemExit(3) from None


if __name__ == "__main__":
    main()
