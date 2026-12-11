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
from threading import Event, Lock, Thread

from pine_replay_checkpoint_codec import CheckpointCancelled, CheckpointError
from pine_replay_session import ReplayCancelled
from .full_context_synthetic import (
    MAX_ROWS, SyntheticFullReplayHost, SyntheticScope, operator_approval,
)

MAX_REQUEST = 1024
_FIELDS = {
    "open": set(), "prepare": {"session"}, "audit": {"session"},
    "seek": {"session", "cursor"}, "close": {"session"},
    "cancel": {"session", "target"},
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
        yield key
    finally:
        os.close(fd)


class _Bridge:
    def __init__(self, host, scope, approval, incoming, outgoing):
        self.host, self.scope, self.approval = host, scope, approval
        self.incoming, self.outgoing = incoming, outgoing
        self.guard = Lock()
        self.output = Lock()
        self.last_id = 0
        self.token = self.lease = self.active = None

    def _send(self, reply):
        line = json.dumps(reply, ensure_ascii=True, separators=(",", ":"), allow_nan=False)
        with self.output:
            self.outgoing.write(line.encode("ascii") + b"\n")
            self.outgoing.flush()

    def _reply(self, rid, *, result=None, error=None):
        self._send({"id": rid, "ok": error is None,
                    **({"result": result} if error is None else {"error": error})})

    def _progress(self, rid, stop, counts):
        with self.guard:
            if not stop.is_set():
                self._send({"id": rid, "event": "progress", **counts})

    def _job(self, rid, req, stop):
        error = result = None
        try:
            if req["op"] == "prepare":
                result = self.host.prepare(self.lease, cancelled=stop.is_set,
                    progress=lambda counts: self._progress(rid, stop, counts))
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
                self._reply(rid, result={"session": self.token, "rows": self.scope.rows,
                                         "anchors": len(self.scope.targets)})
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
                self.lease = self.token = None
                self._reply(rid, result={})
                return
            if op == "seek" and (type(req["cursor"]) is not int or
                                 not 0 <= req["cursor"] <= self.scope.authorized_through):
                self._reply(rid, error="invalid_request")
                return
            stop = Event()
            thread = Thread(target=self._job, args=(rid, req, stop))
            self.active = (rid, stop, thread)
            thread.start()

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
            if active is not None:
                active[2].join()
            if self.lease is not None:
                self.host.close(self.lease)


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
            with _workspace(home) as key:
                scope = SyntheticScope(MAX_ROWS)
                host = SyntheticFullReplayHost(home=home / "packs", scope=scope, key=key)
                _Bridge(host, scope, operator_approval(scope, key),
                        sys.stdin.buffer, sys.stdout.buffer).run()
    except (OSError, ValueError):
        print("synthetic replay worker stopped", file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
