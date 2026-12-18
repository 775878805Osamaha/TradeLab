"""Shared owner-local research process budget; no scheduler or network access."""
import os
import stat
from contextlib import contextmanager


class ResearchWorkerBusy(ValueError):
    """An explicit research run already owns the local worker."""


@contextmanager
def own_research_worker(lab):
    """Only one explicit research run may spend this owner-local budget.

    An OS-held lock needs no persisted running flag or stale lease takeover:
    process exit closes the descriptor. Durable results remain in SQLite.
    """
    import fcntl

    fd = os.open(lab.root, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW | os.O_CLOEXEC)
    try:
        meta = os.fstat(fd)
        if meta.st_uid != os.getuid() or meta.st_mode & (stat.S_IRWXG | stat.S_IRWXO):
            raise ValueError("research worker directory is not owner-only")
        try:
            fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError as exc:
            raise ResearchWorkerBusy("local research worker busy") from exc
        yield
    finally:
        os.close(fd)
