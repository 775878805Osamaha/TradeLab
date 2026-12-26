"""App-private Android host entrypoint for the bounded Desk research bridge."""
from contextlib import contextmanager
import os
from pathlib import Path
import re
import sqlite3
import stat
from threading import Lock

from desk_agent_bridge import BridgeError, prepared
from jobs import JobQueue
from local_worker import LocalLab
from runtime_probe.android_preview_replay import _approved_history

ROOT_NAME = "quant-desk-research-v1"
_MAX_ARTIFACTS = 2048
_MAX_ARTIFACT_BYTES = 48 << 20
_MAX_DATABASE_BYTES = 12 << 20
_CONTENT_NAME = re.compile(r"[a-f0-9]{64}\Z")
_STAGED_DIR = re.compile(r"\.admit-[a-z0-9_]{8}\Z")
_STAGED_ARTIFACT = re.compile(r"\.desk-artifact-[a-z0-9_]{8}\Z")


def _is_private(path, kind):
    try:
        meta = path.lstat()
        return kind(meta.st_mode) and not meta.st_mode & 0o077 and meta.st_uid == os.getuid()
    except OSError:
        return False


def _history_for_home(root):
    runtime = root.parent / "engineering33"
    history = runtime / "trusted-history-v1"
    # engineering33 may predate the private-file permissions; its parent
    # is the private sandbox, but neither it nor the archive may be a symlink.
    if (not runtime.is_dir() or runtime.is_symlink()
            or not _is_private(history, stat.S_ISDIR)
            or not _is_private(history / "approved.meta", stat.S_ISREG)
            or not _is_private(history / "archive.tlh", stat.S_ISREG)):
        return None
    return _approved_history(runtime)


class _MobileQueue(JobQueue):
    def __init__(self, path):
        # All SQLite sidecars are fixed by the app's private directory. Fail
        # closed rather than silently handling a moved or corrupted store.
        for name in (path.name, path.name + "-wal", path.name + "-shm", path.name + "-journal"):
            child = path.with_name(name)
            if os.path.lexists(child) and not _is_private(child, stat.S_ISREG):
                raise ValueError("unsafe mobile research storage")
        if not path.exists():
            fd = os.open(path, os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW | os.O_CLOEXEC | os.O_WRONLY,
                         0o600)
            os.close(fd)
        db = sqlite3.connect(path, timeout=10, isolation_level=None)
        try:
            version = db.execute("PRAGMA user_version").fetchone()[0]
            if version not in (0, 1):
                raise ValueError("unsupported mobile research store version")
            if db.execute("PRAGMA journal_mode = WAL").fetchone() != ("wal",):
                raise ValueError("mobile research requires SQLite WAL")
            if db.execute("PRAGMA quick_check(1)").fetchone() != ("ok",):
                raise ValueError("mobile research storage rejected")
        finally:
            db.close()
        super().__init__(path)
        if version == 0:
            # Migration enrolls the existing research tables in the mobile
            # WAL profile; verify before committing the version marker.
            with self._transaction() as migration:
                migration.execute("PRAGMA user_version=1")

    def _connect(self):
        db = super()._connect()
        try:
            limit = _MAX_DATABASE_BYTES // db.execute("PRAGMA page_size").fetchone()[0]
            if db.execute(f"PRAGMA max_page_count={limit}").fetchone() != (limit,):
                raise ValueError("mobile research database quota")
            db.execute("PRAGMA synchronous=FULL")
            db.execute("PRAGMA wal_autocheckpoint=128")
            db.execute("PRAGMA journal_size_limit=524288")
            return db
        except BaseException:
            db.close()
            raise


class _MobileLab(LocalLab):
    def __init__(self, root):
        self._artifact_lock = Lock()
        super().__init__(root, queue_factory=_MobileQueue)
        # The fixed host lease is already acquired: interrupted uncommitted
        # staging is disposable, but published content is never removed.
        with os.scandir(self.root) as entries:
            for entry in entries:
                path = self.root / entry.name
                if _STAGED_ARTIFACT.fullmatch(entry.name):
                    if not _is_private(path, stat.S_ISREG):
                        raise ValueError("invalid stale research staging")
                    path.unlink()
                elif _STAGED_DIR.fullmatch(entry.name):
                    if not _is_private(path, stat.S_ISDIR):
                        raise ValueError("invalid stale research staging")
                    children = list(path.iterdir())
                    if any(child.name not in {"data.csv", "manifest.json"}
                           or not _is_private(child, stat.S_ISREG) for child in children):
                        raise ValueError("invalid stale research staging")
                    for child in children:
                        child.unlink()
                    path.rmdir()

    def put(self, blob):
        from hashlib import sha256

        with self._artifact_lock:
            key = sha256(blob).hexdigest()
            target = self.root / key
            if os.path.lexists(target):
                # Bounded verification is enough: immutable published files
                # are never rewritten, even when storage is already full.
                self.get(key, max_bytes=len(blob))
                return key
            size, count = len(blob), 1
            with os.scandir(self.root) as entries:
                for entry in entries:
                    if _CONTENT_NAME.fullmatch(entry.name):
                        meta = entry.stat(follow_symlinks=False)
                        if not stat.S_ISREG(meta.st_mode) or meta.st_uid != os.getuid():
                            raise ValueError("invalid mobile research artifact")
                        size += meta.st_size
                        count += 1
                        if size > _MAX_ARTIFACT_BYTES or count > _MAX_ARTIFACTS:
                            raise BridgeError("artifact_quota")
            if size > _MAX_ARTIFACT_BYTES:
                raise BridgeError("artifact_quota")
            return super().put(blob)


@contextmanager
def prepare_fixed(home, inbound, outbound):
    """Open before Binder ACK. File descriptors remain owned by the host."""
    root = Path(home)
    # Android creates no_backup with 0771; the dedicated child is 0700.
    # Never rely on that broad parent mode to protect research bytes.
    parent = root.parent.lstat()
    if (not root.is_absolute() or root.name != ROOT_NAME or root.parent.name != "no_backup"
            or not stat.S_ISDIR(parent.st_mode) or parent.st_uid != os.getuid()
            or parent.st_gid != os.getgid() or parent.st_mode & 0o002
            or root.parent.resolve(strict=True) != root.parent
            or type(inbound) is not int or type(outbound) is not int
            or min(inbound, outbound) < 0 or inbound == outbound):
        raise ValueError("invalid mobile research host")
    provider = _history_for_home(root)
    with prepared(root, provider, lab_factory=_MobileLab) as bridge:
        with os.fdopen(inbound, "rb", closefd=False) as incoming, \
                os.fdopen(outbound, "wb", closefd=False) as outgoing:
            yield lambda: bridge.serve(incoming, outgoing)
