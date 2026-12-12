"""Host-only authenticated discovery and audit of existing segmented Replay packs.

Isolated from the files that define checkpoint provenance: inspection does
not alter runtime execution, serialization, or trust at seek time.
"""
from decimal import DecimalException
import os
from selectors import DefaultSelector, EVENT_READ
import signal
import sys
from threading import active_count, current_thread, main_thread

from pine_frontend import PineError
from pine_replay_checkpoint import restore
from pine_replay_checkpoint_codec import CheckpointCancelled, check_cancelled
from pine_replay_checkpoint_segments import ReplayCheckpointSegmentStore
from pine_replay_session import ReplayCancelled, _fork_engine


def _discover(session, through, cancelled):
    if (not isinstance(session._durable, ReplayCheckpointSegmentStore)
            or type(through) is not int or not 0 <= through <= session.length):
        raise PineError("authenticated Replay index requires a valid packed-store prefix")
    check_cancelled(cancelled)
    if not through:
        return None, ()
    route = session._provenance_digest(cancelled)
    return route, session._durable.candidates(route, through, cancelled=cancelled)


def inspect_index(session, *, authorized_through, cancelled=None):
    """Return a signed directory count for the trusted prefix, not checkpoint state."""
    try:
        _, cursors = _discover(session, authorized_through, cancelled)
        return len(cursors)
    except CheckpointCancelled as exc:
        raise ReplayCancelled("Replay index discovery cancelled") from exc


_AUDIT_ERRORS = (OSError, ValueError, TypeError, AttributeError, RecursionError, DecimalException)


def _record_rejected(session, route, cursor, cancelled):
    """Always re-authenticate and restore this record with seek's checks."""
    check_cancelled(cancelled)
    try:
        doc = session._durable.get(route, cursor, cancelled=cancelled)
        seeds = tuple((key, _fork_engine(engine)) for key, engine in session._seed)
        restore(doc, cursor, seeds, session._bars[cursor - 1],
                context=session._request_context, cancelled=cancelled)
        return False
    except CheckpointCancelled:
        raise
    except _AUDIT_ERRORS:
        return True


def _standalone_linux():
    if (sys.platform != "linux" or hasattr(sys, "getandroidapilevel") or
            current_thread() is not main_thread() or active_count() != 1):
        return False
    try:
        # Also detect native extension threads not registered with threading.
        return len(os.listdir("/proc/self/task")) == 1
    except OSError:
        return False


def _parallel_verify(session, route, cursors, cancelled, progress, workers):
    """Standalone Linux-only audit. Child output is one status bit per record.

    Workers inherit the already authorized session and authenticate with
    ordinary store reads. Parent-pipe EOF cancels work if the host dies.
    The threaded app worker must keep using the sequential implementation.
    """
    if not _standalone_linux():
        raise PineError("parallel Replay audit requires a standalone single-threaded Linux host")
    if not cursors:
        return 0

    worker_count = min(workers, len(cursors))
    stop_r, stop_w = os.pipe()
    children = set()
    readers = set()
    rejected = checked = 0
    try:
        os.set_blocking(stop_r, False)
        with DefaultSelector() as pending:
            for start in range(worker_count):
                check_cancelled(cancelled)
                subset = cursors[start::worker_count]
                reader, writer = os.pipe()
                try:
                    pid = os.fork()
                except BaseException:
                    os.close(reader)
                    os.close(writer)
                    raise
                if pid == 0:
                    code = 1
                    try:
                        os.close(stop_w)
                        os.close(reader)
                        pending.close()
                        for other in readers:
                            os.close(other)

                        def stopped():
                            try:
                                return os.read(stop_r, 1) == b""
                            except BlockingIOError:
                                return False

                        for cursor in subset:
                            failed = _record_rejected(session, route, cursor, stopped)
                            os.write(writer, bytes([failed]))
                        check_cancelled(stopped)
                        code = 0
                    finally:
                        os._exit(code)
                children.add(pid)
                os.close(writer)
                readers.add(reader)
                pending.register(reader, EVENT_READ, [len(subset)])

            while pending.get_map():
                check_cancelled(cancelled)
                for key, _ in pending.select(.05):
                    packet = os.read(key.fd, 4096)
                    if not packet:
                        if key.data[0]:
                            raise PineError("isolated Replay audit ended before completing its records")
                        pending.unregister(key.fd)
                        readers.remove(key.fd)
                        os.close(key.fd)
                        continue
                    if len(packet) > key.data[0] or any(bit > 1 for bit in packet):
                        raise PineError("invalid isolated Replay audit count")
                    key.data[0] -= len(packet)
                    for bit in packet:
                        check_cancelled(cancelled)
                        checked += 1
                        rejected += bit
                        if progress is not None:
                            progress(checked, len(cursors), rejected)
            check_cancelled(cancelled)
            for pid in tuple(children):
                _, status = os.waitpid(pid, 0)
                children.remove(pid)
                if status != 0:
                    raise PineError("isolated Replay audit worker failed")
    finally:
        for fd in readers:
            os.close(fd)
        os.close(stop_w)
        os.close(stop_r)
        for pid in children:
            try:
                os.kill(pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
        for pid in children:
            os.waitpid(pid, 0)

    if checked != len(cursors):
        raise PineError("incomplete isolated Replay audit")
    return rejected


def verify_index(session, *, authorized_through, cancelled=None, progress=None, workers=1):
    """Deep audit of signed records and graph restore; never publishes state.

    Workers=1 remains the default for the app and wire. Only a trusted
    standalone, single-threaded Linux host can opt in to 2–4 processes.
    Neither worker-result bits nor prior creation certify a subsequent seek.
    """
    if type(workers) is not int or not 1 <= workers <= 4:
        raise PineError("invalid isolated Replay audit worker count")
    try:
        route, found = _discover(session, authorized_through, cancelled)
        cursors = tuple(reversed(found))
        if workers != 1:
            return len(cursors), _parallel_verify(session, route, cursors, cancelled, progress, workers)
        rejected = 0
        for checked, cursor in enumerate(cursors, 1):
            rejected += _record_rejected(session, route, cursor, cancelled)
            if progress is not None:
                progress(checked, len(cursors), rejected)
        check_cancelled(cancelled)
    except CheckpointCancelled as exc:
        raise ReplayCancelled("Replay index verification cancelled") from exc
    return len(cursors), rejected
