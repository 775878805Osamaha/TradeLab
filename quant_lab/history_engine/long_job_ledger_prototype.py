"""Host-only durable cumulative reservation witness. No executable job grant.

An external trusted supervisor must maintain the latest head independently.
Crash between ledger publication and supervisor head acknowledgement is
intentionally fail-closed. No runtime or Android route imports this module.
"""
from contextlib import contextmanager
from dataclasses import asdict, dataclass
import fcntl
from hashlib import sha256
import hmac
import json
import os
from pathlib import Path
import re
import stat
import tempfile


class LedgerError(ValueError):
    pass


_TAG = re.compile(r"[0-9a-f]{64}\Z")
_MAX_STATE_BYTES = 8192
_DOMAIN = b"TradeLab long-job ledger host prototype v1\0"
_MAX_INT = (1 << 63) - 1
_UNITS = ("rows", "cpu_ms", "elapsed_ms", "read_bytes")


def _integer(value, *, minimum=0):
    if type(value) is not int or not minimum <= value <= _MAX_INT:
        raise LedgerError("invalid bounded integer")
    return value


def _tag(value):
    if type(value) is not str or not _TAG.fullmatch(value):
        raise LedgerError("invalid digest")
    return value


def _private(info, kind):
    if (not kind(info.st_mode) or info.st_uid != os.getuid()
            or stat.S_IMODE(info.st_mode) != (0o700 if kind is stat.S_ISDIR else 0o600)):
        raise LedgerError("ledger files must be private")


@dataclass(frozen=True, slots=True)
class Units:
    rows: int
    cpu_ms: int
    elapsed_ms: int
    read_bytes: int

    def __post_init__(self):
        for name in _UNITS:
            _integer(getattr(self, name), minimum=1)


@dataclass(frozen=True, slots=True)
class Policy:
    scope_sha256: str
    target_rows: int
    budget: Units
    expires_utc_ms: int

    def __post_init__(self):
        _tag(self.scope_sha256)
        _integer(self.target_rows, minimum=1)
        _integer(self.expires_utc_ms, minimum=1)
        if type(self.budget) is not Units or self.target_rows > self.budget.rows:
            raise LedgerError("scope exceeds cumulative row allowance")


class LongJobLedgerPrototype:
    """One reservation at a time, charged in advance without refunds.

    Use only an owner-private directory. The externally held head is required
    for every read/mutation and cannot be reconstructed from old copies. The
    prototype does not measure CPU/wall itself, prevent arbitrary outside
    writes, validate checkpoint blobs, or supervise a running strategy.
    """

    def __init__(self, directory, *, secret, policy, clock_ms):
        self.directory = Path(directory)
        _private(self.directory.lstat(), stat.S_ISDIR)
        if type(secret) is not bytes or len(secret) != 32 or type(policy) is not Policy or not callable(clock_ms):
            raise LedgerError("invalid supervisor policy")
        self._key = secret
        self._policy = policy
        self._clock = clock_ms
        self._file = self.directory / "long-job-ledger.json"
        self._lock = self.directory / "long-job-ledger.lock"

    @staticmethod
    def _json(value):
        return json.dumps(value, ensure_ascii=True, separators=(",", ":"), sort_keys=True).encode("ascii")

    def _mac(self, state):
        return hmac.digest(self._key, _DOMAIN + self._json(state), sha256).hex()

    @contextmanager
    def _exclusive(self):
        _private(self.directory.lstat(), stat.S_ISDIR)
        descriptor = os.open(self._lock, os.O_WRONLY | os.O_CREAT | os.O_NOFOLLOW, 0o600)
        try:
            _private(os.fstat(descriptor), stat.S_ISREG)
            fcntl.flock(descriptor, fcntl.LOCK_EX)
            yield
        finally:
            os.close(descriptor)

    def _publish(self, state):
        head = self._mac(state)
        raw = self._json({"state": state, "head": head})
        if len(raw) > _MAX_STATE_BYTES:
            raise LedgerError("ledger envelope exceeds bound")
        descriptor, stage = tempfile.mkstemp(prefix=".long-job-", dir=self.directory)
        try:
            with os.fdopen(descriptor, "wb") as out:
                out.write(raw)
                out.flush()
                os.fsync(out.fileno())
            os.replace(stage, self._file)
            directory = os.open(self.directory, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
            try:
                os.fsync(directory)
            finally:
                os.close(directory)
        finally:
            Path(stage).unlink(missing_ok=True)
        return head

    def _now(self, minimum):
        now = _integer(self._clock(), minimum=minimum)
        if now >= self._policy.expires_utc_ms:
            raise LedgerError("absolute job deadline expired")
        return now

    def initialize(self):
        """Create once. The supervisor must durably retain the returned head."""
        with self._exclusive():
            if self._file.exists() or self._file.is_symlink():
                raise LedgerError("job already initialized")
            now = self._now(0)
            return self._publish({
                "version": 1, "policy": asdict(self._policy), "revision": 0,
                "last_utc_ms": now, "cursor": 0, "checkpoint": None,
                "charged": dict.fromkeys(_UNITS, 0), "active": None,
            })

    def _authenticated(self, expected_head):
        _tag(expected_head)
        descriptor = os.open(self._file, os.O_RDONLY | os.O_NONBLOCK | os.O_NOFOLLOW)
        with os.fdopen(descriptor, "rb") as source:
            _private(os.fstat(descriptor), stat.S_ISREG)
            raw = source.read(_MAX_STATE_BYTES + 1)
        if len(raw) > _MAX_STATE_BYTES:
            raise LedgerError("unbounded ledger envelope")
        try:
            data = json.loads(raw)
            state = data["state"]
            head = _tag(data["head"])
            if set(data) != {"state", "head"} or self._json(data) != raw:
                raise LedgerError("noncanonical ledger envelope")
            if not hmac.compare_digest(self._mac(state), head):
                raise LedgerError("ledger authentication failed")
            if not hmac.compare_digest(head, expected_head):
                raise LedgerError("stale or rolled-back ledger head")
            if state["version"] != 1 or state["policy"] != asdict(self._policy):
                raise LedgerError("ledger scope differs from supervisor policy")
        except (KeyError, TypeError, json.JSONDecodeError, UnicodeError, RecursionError) as exc:
            raise LedgerError("invalid ledger envelope") from exc
        return state

    def inspect(self, *, expected_head):
        with self._exclusive():
            return self._authenticated(expected_head)

    def reserve(self, *, expected_head, end_cursor, allowance):
        """Burn the full allowance before returning the single active lease."""
        if type(allowance) is not Units:
            raise LedgerError("invalid reservation")
        end = _integer(end_cursor, minimum=1)
        with self._exclusive():
            state = self._authenticated(expected_head)
            now = self._now(state["last_utc_ms"])
            start = state["cursor"]
            if state["active"] is not None or not start < end <= self._policy.target_rows:
                raise LedgerError("invalid or overlapping reservation")
            if allowance.rows < end - start:
                raise LedgerError("reservation cannot underfund requested rows")
            if allowance.elapsed_ms > self._policy.expires_utc_ms - now:
                raise LedgerError("reservation exceeds remaining absolute deadline")
            charged = {name: state["charged"][name] + getattr(allowance, name) for name in _UNITS}
            if any(amount > getattr(self._policy.budget, name) for name, amount in charged.items()):
                raise LedgerError("cumulative reservation budget exhausted")
            lease = _integer(state["revision"] + 1, minimum=1)
            state.update(revision=lease, last_utc_ms=now, charged=charged, active={
                "lease": lease, "start": start, "end": end,
                "deadline_utc_ms": now + allowance.elapsed_ms,
            })
            return self._publish(state), lease

    def commit(self, *, expected_head, lease, checkpoint_sha256):
        """Advance only through the supervisor-attested complete checkpoint."""
        _tag(checkpoint_sha256)
        lease = _integer(lease, minimum=1)
        with self._exclusive():
            state = self._authenticated(expected_head)
            now = self._now(state["last_utc_ms"])
            active = state["active"]
            if active is None or active["lease"] != lease or active["start"] != state["cursor"]:
                raise LedgerError("stale or unowned reservation")
            if now >= active["deadline_utc_ms"]:
                raise LedgerError("reservation time budget exceeded")
            state.update(revision=_integer(state["revision"] + 1),
                         last_utc_ms=now, cursor=active["end"],
                         checkpoint=checkpoint_sha256, active=None)
            return self._publish(state)

    def abandon(self, *, expected_head, lease):
        """Retire uncertainty or cancellation without advancing or refunding."""
        lease = _integer(lease, minimum=1)
        with self._exclusive():
            state = self._authenticated(expected_head)
            now = _integer(self._clock(), minimum=state["last_utc_ms"])
            if state["active"] is None or state["active"]["lease"] != lease:
                raise LedgerError("stale or unowned reservation")
            state.update(revision=_integer(state["revision"] + 1), last_utc_ms=now, active=None)
            return self._publish(state)
