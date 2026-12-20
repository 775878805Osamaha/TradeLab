"""Bounded stdio bridge for the fixed synthetic Replay preview (no network).
A trusted launcher may retain an owner-private workspace across restarts.
The inherited pipe is not an authentication service or same-UID sandbox.
"""
import argparse
from contextlib import contextmanager, nullcontext
import fcntl
import hmac
import json
import os
from pathlib import Path
import secrets
import stat
import sys
from tempfile import NamedTemporaryFile, TemporaryDirectory
from threading import Condition, Event, Lock, Thread
from time import monotonic

from pine_replay_checkpoint_codec import CheckpointCancelled, CheckpointError
from pine_replay_session import ReplayCancelled
from .full_context_synthetic import (
    MAX_ROWS, SyntheticFullReplayHost, SyntheticScope, operator_approval,
)

MAX_REQUEST = 1024
_FIELDS = {
    "open": set(), "prepare": {"session"}, "audit": {"session"},
    "seek": {"session", "cursor"}, "close": {"session"},
    "cancel": {"session", "target"}, "remember": {"session", "cursor"},
}


def _valid_id(value):
    return type(value) is int and 1 <= value < 2**31


def _unique_fields(pairs):
    result = {}
    for name, value in pairs:
        if name in result:
            raise ValueError("duplicate field")
        result[name] = value
    return result


@contextmanager
def _workspace(home):
    if not home.is_absolute():
        raise ValueError("absolute workspace required")
    fd = os.open(home, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    try:
        meta = os.fstat(fd)
        if meta.st_uid != os.geteuid() or stat.S_IMODE(meta.st_mode) != 0o700:
            raise ValueError("owner-private workspace required")
        fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        name = ".synthetic-ipc-key-v1"
        try:
            key_fd = os.open(name, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=fd)
        except FileNotFoundError:
            if os.path.lexists(home / "packs"):
                raise ValueError("existing packs without key")
            key = secrets.token_bytes(32)
            staged = None
            try:
                with NamedTemporaryFile(dir=home, prefix=".ipc-key-", delete=False) as file:
                    staged = file.name
                    file.write(key)
                    file.flush()
                    os.fsync(file.fileno())
                os.replace(staged, home / name)
                staged = None
                os.fsync(fd)
            finally:
                if staged is not None:
                    os.unlink(staged)
        else:
            with os.fdopen(key_fd, "rb") as file:
                meta = os.fstat(file.fileno())
                if (not stat.S_ISREG(meta.st_mode) or meta.st_uid != os.geteuid()
                        or stat.S_IMODE(meta.st_mode) != 0o600 or meta.st_nlink != 1):
                    raise ValueError("invalid key file")
                key = file.read(33)
                if len(key) != 32:
                    raise ValueError("invalid key length")
        yield key, fd
    finally:
        os.close(fd)


class _Bookmark:
    """Only a cursor, never a serialized projection or a reusable lease."""
    name = ".synthetic-bookmark-v1"
    _domain = b"tradelab-synthetic-resume-v1\0"

    def __init__(self, fd, key, approval, ceiling):
        self.fd, self.key, self.approval, self.ceiling = fd, key, approval, ceiling

    def _tag(self, encoded):
        return hmac.digest(self.key, self._domain + self.approval + encoded, "sha256")

    def read(self):
        try:
            fd = os.open(self.name, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=self.fd)
        except FileNotFoundError:
            return {"status": "empty", "cursor": None}
        except OSError:
            return {"status": "rejected", "cursor": None}
        with os.fdopen(fd, "rb") as saved:
            try:
                meta = os.fstat(saved.fileno())
                if (not stat.S_ISREG(meta.st_mode) or meta.st_uid != os.geteuid()
                        or stat.S_IMODE(meta.st_mode) != 0o600 or meta.st_nlink != 1
                        or meta.st_size != 36):
                    raise ValueError("invalid bookmark file")
                raw = saved.read(37)
                encoded = raw[:4]
                cursor = int.from_bytes(encoded, "big")
                if len(raw) != 36 or cursor > self.ceiling or not hmac.compare_digest(raw[4:], self._tag(encoded)):
                    raise ValueError("invalid bookmark context")
                return {"status": "available", "cursor": cursor}
            except (OSError, ValueError):
                return {"status": "rejected", "cursor": None}

    def write(self, cursor):
        encoded = cursor.to_bytes(4, "big")
        staged = f".synthetic-bookmark-{secrets.token_hex(16)}.tmp"
        fd = os.open(staged, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW,
                     0o600, dir_fd=self.fd)
        try:
            with os.fdopen(fd, "wb") as file:
                file.write(encoded + self._tag(encoded))
                file.flush()
                os.fsync(file.fileno())
            os.replace(staged, self.name, src_dir_fd=self.fd, dst_dir_fd=self.fd)
            os.fsync(self.fd)
        finally:
            try:
                os.unlink(staged, dir_fd=self.fd)
            except FileNotFoundError:
                pass


class _ProgressCadence:
    """Coalesce transport/UI updates, not durable writes or cancel probes."""

    def __init__(self, clock=monotonic):
        self.clock = clock
        self.last_saved, self.last_at = None, None

    def due(self, counts):
        saved, target = counts["saved"], counts["requested"]
        previous = self.last_saved
        if previous is not None and saved <= previous:
            return False
        now = self.clock()
        if (previous is None or saved == target or saved - previous >= 16
                or now - self.last_at >= .150):
            self.last_saved, self.last_at = saved, now
            return True
        return False


class _Bridge:
    def __init__(self, host, scope, approval, incoming, outgoing, bookmark=None):
        self.host, self.scope, self.approval = host, scope, approval
        self.incoming, self.outgoing = incoming, outgoing
        self.guard = Condition(Lock())
        self.worker = None
        self.shutdown = False
        self.output = Lock()
        self.last_id = 0
        self.token = self.lease = self.active = None
        self.bookmark, self.last_frame = bookmark, None

    def _send(self, reply):
        line = json.dumps(reply, ensure_ascii=True, separators=(",", ":"), allow_nan=False)
        with self.output:
            self.outgoing.write(line.encode("ascii") + b"\n")
            self.outgoing.flush()

    def _reply(self, rid, *, result=None, error=None):
        self._send({"id": rid, "ok": error is None,
                    **({"result": result} if error is None else {"error": error})})

    def _progress(self, rid, stop, cadence, counts):
        # One job owns its own counter. Do not contend with the command
        # reader for every durable checkpoint; still recheck cancel under lock
        # before serializing a chosen event.
        if stop.is_set() or not cadence.due(counts):
            return
        with self.guard:
            if not stop.is_set():
                self._send({"id": rid, "event": "progress", **counts})

    def _job(self, rid, req, stop):
        error = result = None
        try:
            if req["op"] == "prepare":
                cadence = _ProgressCadence()
                result = self.host.prepare(self.lease, cancelled=stop.is_set,
                    progress=lambda counts: self._progress(rid, stop, cadence, counts))
            elif req["op"] == "audit":
                result = self.host.audit(self.lease, cancelled=stop.is_set)
            else:
                result = self.host.seek(self.lease, req["cursor"], cancelled=stop.is_set, include_volume=True)
        except (CheckpointCancelled, ReplayCancelled):
            error = "cancelled"
        except CheckpointError:
            error = "cache_rejected"
        except Exception:
            error = "worker_failure"
        with self.guard:
            self.active = None
            if req["op"] == "seek" and error is None and not stop.is_set():
                self.last_frame = (rid, result["cursor"])
            self._reply(rid, result=result, error="cancelled" if stop.is_set() else error)

    def _dispatch(self, req):
        rid = req.get("id")
        if not _valid_id(rid) or rid <= self.last_id:
            self._reply(None, error="invalid_request")
            return
        self.last_id = rid
        op = req.get("op")
        if (type(op) is not str or op not in _FIELDS
                or req.keys() != {"id", "op"} | _FIELDS[op]):
            self._reply(rid, error="invalid_request")
            return
        with self.guard:
            if op == "open":
                if self.lease is not None:
                    self._reply(rid, error="session_active")
                    return
                try:
                    self.lease = self.host.open(self.approval)
                except (CheckpointError, OSError, ValueError):
                    self._reply(rid, error="cache_rejected")
                    return
                self.token = secrets.token_hex(24)
                self.last_frame = None
                self._reply(rid, result={"session": self.token, "rows": self.scope.rows,
                                         "anchors": len(self.scope.targets),
                                         "bookmark": self.bookmark.read() if self.bookmark else
                                         {"status": "disabled", "cursor": None}})
                return
            token = req["session"]
            if (self.token is None or type(token) is not str or len(token) != 48
                    or not token.isascii() or not hmac.compare_digest(token, self.token)):
                self._reply(rid, error="stale_session")
                return
            if op == "cancel":
                target = req["target"]
                if not _valid_id(target):
                    self._reply(rid, error="invalid_request")
                elif self.active is None or self.active[0] != target:
                    self._reply(rid, error="operation_not_active")
                else:
                    self.active[1].set()
                    self._reply(rid, result={"target": target})
                return
            if self.active is not None:
                self._reply(rid, error="busy")
                return
            if op == "close":
                self.host.close(self.lease)
                self.lease = self.token = self.last_frame = None
                self._reply(rid, result={})
                return
            if op in {"seek", "remember"} and (type(req["cursor"]) is not int or
                    not 0 <= req["cursor"] <= self.scope.authorized_through):
                self._reply(rid, error="invalid_request")
                return
            if op == "remember":
                # No commit from a guess, an old operation, or a previous lease.
                if self.bookmark is None:
                    self._reply(rid, error="bookmark_disabled")
                elif self.last_frame != (rid - 1, req["cursor"]):
                    self._reply(rid, error="unpublished_cursor")
                else:
                    try:
                        self.bookmark.write(req["cursor"])
                    except OSError:
                        self._reply(rid, error="bookmark_unavailable")
                    else:
                        self._reply(rid, result={"cursor": req["cursor"]})
                return
            if op == "seek":
                self.last_frame = None
            stop = Event()
            # A single slot, never a backlog. Keep input responsive to cancel.
            if self.worker is None:
                self.worker = Thread(target=self._serve, name="ReplayBridge")
                self.worker.start()
            self.active = (rid, stop, req)
            self.guard.notify()

    def _serve(self):
        while True:
            with self.guard:
                self.guard.wait_for(lambda: self.active is not None or self.shutdown)
                if self.active is None:
                    return
                rid, stop, req = self.active
            self._job(rid, req, stop)

    def run(self):
        try:
            while line := self.incoming.readline(MAX_REQUEST + 1):
                if len(line) > MAX_REQUEST or not line.endswith(b"\n"):
                    self._reply(None, error="invalid_request")
                    return
                try:
                    req = json.loads(line.decode("utf-8"), object_pairs_hook=_unique_fields)
                except (UnicodeError, ValueError, RecursionError):
                    req = None
                if type(req) is not dict:
                    self._reply(None, error="invalid_request")
                else:
                    self._dispatch(req)
        finally:
            with self.guard:
                active = self.active
                if active is not None:
                    active[1].set()
                self.shutdown = True
                self.guard.notify()
            if self.worker is not None:
                self.worker.join()
            if self.lease is not None:
                self.host.close(self.lease)


@contextmanager
def prepared_fixed_synthetic(home, incoming, outgoing, *, persistent):
    """Acquire the fixed scope and retain its workspace lock for the worker lifetime."""
    with _workspace(home) as (key, fd):
        scope = SyntheticScope(MAX_ROWS)
        host = SyntheticFullReplayHost(home=home / "packs", scope=scope, key=key)
        approval = operator_approval(scope, key)
        bookmark = _Bookmark(fd, key, approval, scope.authorized_through) if persistent else None
        yield _Bridge(host, scope, approval, incoming, outgoing, bookmark).run


def serve_fixed_synthetic(home, incoming, outgoing, *, persistent):
    """Shared trusted launcher entry. Caller supplies only local inherited pipes."""
    with prepared_fixed_synthetic(home, incoming, outgoing, persistent=persistent) as run:
        run()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--state-dir", type=Path, help="trusted, existing owner-only directory")
    args = parser.parse_args()
    os.umask(0o077)
    home_context = (nullcontext(args.state_dir) if args.state_dir is not None
                    else TemporaryDirectory(prefix="tradelab-synthetic-ipc-"))
    try:
        with home_context as name:
            home = Path(name)
            serve_fixed_synthetic(home, sys.stdin.buffer, sys.stdout.buffer,
                                  persistent=args.state_dir is not None)
    except (OSError, ValueError):
        print("synthetic replay worker stopped", file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
