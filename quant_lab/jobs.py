"""Local durable research work queue, not a scheduler or a trading service.

Trusted operators enqueue verified dataset receipt/hash pairs. Trusted workers
resolve those immutable references; the queue never interprets paths, executes
user code, runs subprocesses, or connects to any provider. Use one local
SQLite file on the owning server, not a network filesystem.
"""
from __future__ import annotations

from contextlib import contextmanager
from dataclasses import dataclass
from hashlib import sha256
from hmac import compare_digest
import json
import math
import re
import sqlite3
import time
from uuid import uuid4


_KINDS = frozenset({"development", "breakout"})
_PROVIDERS = frozenset({"binance", "ctrader"})
_REQUEST = re.compile(r"[A-Za-z0-9][A-Za-z0-9_.:-]{0,127}\Z")
_SYMBOL = re.compile(r"[A-Za-z0-9][A-Za-z0-9_.:-]{0,47}\Z")
_FRAME = re.compile(r"[1-9][0-9]{0,3}[mhdw]\Z")
_HASH = re.compile(r"[0-9a-f]{64}\Z")


class StaleLease(RuntimeError):
    """A worker has lost its authority to mutate this job."""


@dataclass(frozen=True)
class Lease:
    job_id: str
    token: str
    generation: int
    expires_at: float
    kind: str
    provider: str
    symbol: str
    timeframe: str
    input_sha256: str
    receipt_sha256: str
    checkpoint_sha256: str | None


def _match(pattern, value, label):
    if not isinstance(value, str) or not pattern.fullmatch(value):
        raise ValueError(f"invalid {label}")
    return value


def _seconds(value):
    if (type(value) not in (float, int) or not math.isfinite(value)
            or not 1 <= value <= 86400):
        raise ValueError("lease duration must be within 1–86400 seconds")
    return float(value)


class JobQueue:
    def __init__(self, path, clock=time.time):
        self.path = str(path)
        if not self.path or self.path == ":memory:":
            raise ValueError("a durable SQLite file is required")
        self.clock = clock
        with self._transaction() as db:
            db.execute("""CREATE TABLE IF NOT EXISTS research_jobs (
                job_id TEXT PRIMARY KEY, request_id TEXT UNIQUE NOT NULL,
                fingerprint TEXT NOT NULL, kind TEXT NOT NULL,
                provider TEXT NOT NULL, symbol TEXT NOT NULL, timeframe TEXT NOT NULL,
                input_sha256 TEXT NOT NULL, receipt_sha256 TEXT NOT NULL,
                state TEXT NOT NULL CHECK (state IN
                    ('queued','running','completed','failed','stopped')),
                generation INTEGER NOT NULL DEFAULT 0,
                max_attempts INTEGER NOT NULL,
                created_at REAL NOT NULL,
                lease_token TEXT, lease_until REAL, checkpoint_sha256 TEXT,
                result_sha256 TEXT,
                CHECK ((state = 'running' AND lease_token IS NOT NULL AND lease_until IS NOT NULL)
                    OR (state != 'running' AND lease_token IS NULL AND lease_until IS NULL))
            )""")
            db.execute("""CREATE TABLE IF NOT EXISTS research_job_audit (
                event_id INTEGER PRIMARY KEY, job_id TEXT NOT NULL REFERENCES research_jobs,
                generation INTEGER NOT NULL, event TEXT NOT NULL, at REAL NOT NULL
            )""")
            db.execute("""CREATE TABLE IF NOT EXISTS research_job_completion (
                job_id TEXT PRIMARY KEY REFERENCES research_jobs,
                generation INTEGER NOT NULL, token_digest TEXT NOT NULL
            )""")
            db.execute("CREATE INDEX IF NOT EXISTS research_jobs_running_expiry "
                       "ON research_jobs(lease_until) WHERE state='running'")
            db.execute("CREATE INDEX IF NOT EXISTS research_jobs_claim "
                       "ON research_jobs(state, kind, created_at, job_id)")

    def _connect(self):
        return sqlite3.connect(self.path, timeout=10, isolation_level=None)

    @contextmanager
    def _transaction(self):
        db = self._connect()
        db.row_factory = sqlite3.Row
        try:
            db.execute("PRAGMA foreign_keys = ON")
            db.execute("BEGIN IMMEDIATE")
            yield db
            db.execute("COMMIT")
        except BaseException:
            if db.in_transaction:
                db.execute("ROLLBACK")
            raise
        finally:
            db.close()

    def _now(self):
        now = self.clock()
        if type(now) not in (int, float) or not math.isfinite(now) or now < 0:
            raise ValueError("invalid UTC epoch clock")
        return now

    @staticmethod
    def _audit(db, job_id, generation, event, now):
        db.execute("INSERT INTO research_job_audit(job_id,generation,event,at) VALUES(?,?,?,?)",
                   (job_id, generation, event, now))

    def enqueue(self, request_id, kind, provider, symbol, timeframe,
                input_sha256, receipt_sha256, max_attempts=3):
        _match(_REQUEST, request_id, "request ID")
        if not isinstance(kind, str) or kind not in _KINDS:
            raise ValueError("only registered offline research kinds are allowed")
        if not isinstance(provider, str) or provider not in _PROVIDERS:
            raise ValueError("unregistered provider")
        _match(_SYMBOL, symbol, "instrument")
        _match(_FRAME, timeframe, "timeframe")
        _match(_HASH, input_sha256, "dataset SHA-256")
        _match(_HASH, receipt_sha256, "receipt SHA-256")
        if kind == "breakout" and (provider, timeframe) != ("binance", "1m"):
            raise ValueError("breakout requires Binance spot 1m scope")
        if type(max_attempts) is not int or not 1 <= max_attempts <= 5:
            raise ValueError("max_attempts must be 1–5")
        data = (kind, provider, symbol, timeframe, input_sha256, receipt_sha256, max_attempts)
        fingerprint = sha256(json.dumps(data, separators=(",", ":")).encode()).hexdigest()
        job_id = sha256(("tradelab.research-job.v1\0" + request_id).encode()).hexdigest()
        with self._transaction() as db:
            existing = db.execute(
                "SELECT fingerprint FROM research_jobs WHERE job_id=?", (job_id,)
            ).fetchone()
            if existing:
                if existing["fingerprint"] != fingerprint:
                    raise ValueError("request ID already used with different research input")
                return job_id
            now = self._now()
            db.execute("""INSERT INTO research_jobs(
                job_id,request_id,fingerprint,kind,provider,symbol,timeframe,
                input_sha256,receipt_sha256,max_attempts,state,created_at
            ) VALUES(?,?,?,?,?,?,?,?,?,?,'queued',?)""",
                       (job_id, request_id, fingerprint, *data, now))
            self._audit(db, job_id, 0, "queued", now)
        return job_id

    def claim(self, lease_seconds=60, *, kinds=None):
        length = _seconds(lease_seconds)
        allowed = tuple(sorted(_KINDS if kinds is None else set(kinds)))
        if not allowed or any(k not in _KINDS for k in allowed):
            raise ValueError("invalid registered job kinds")
        with self._transaction() as db:
            now = self._now()
            for row in db.execute("SELECT job_id,generation,max_attempts FROM research_jobs "
                                  "WHERE state='running' AND lease_until<=?", (now,)).fetchall():
                state = "queued" if row["generation"] < row["max_attempts"] else "failed"
                db.execute("UPDATE research_jobs SET state=?, lease_token=NULL, lease_until=NULL "
                           "WHERE job_id=?", (state, row["job_id"]))
                self._audit(db, row["job_id"], row["generation"], "expired_" + state, now)
            placeholders = ",".join("?" for _ in allowed)
            row = db.execute(f"""SELECT * FROM research_jobs WHERE state='queued'
                AND generation < max_attempts AND kind IN ({placeholders})
                ORDER BY created_at,job_id LIMIT 1""", allowed).fetchone()
            if row is None:
                return None
            generation = row["generation"] + 1
            expires = now + length
            token = uuid4().hex
            db.execute("UPDATE research_jobs SET state='running', generation=?, "
                       "lease_token=?, lease_until=? WHERE job_id=?",
                       (generation, token, expires, row["job_id"]))
            self._audit(db, row["job_id"], generation, "claimed", now)
            return self._lease(row, token, generation, expires)

    @staticmethod
    def _lease(row, token, generation, expiry):
        return Lease(row["job_id"], token, generation, expiry,
                     row["kind"], row["provider"], row["symbol"], row["timeframe"],
                     row["input_sha256"], row["receipt_sha256"], row["checkpoint_sha256"])

    @staticmethod
    def _active(db, lease, now):
        if not isinstance(lease, Lease):
            raise TypeError("a lease is required")
        row = db.execute("""SELECT * FROM research_jobs WHERE job_id=?
            AND state='running' AND generation=? AND lease_token=? AND lease_until>?""",
                         (lease.job_id, lease.generation, lease.token, now)).fetchone()
        if row is None:
            raise StaleLease("stale, expired, or stopped job lease")
        return row

    def renew(self, lease, lease_seconds=60):
        length = _seconds(lease_seconds)
        with self._transaction() as db:
            now = self._now()
            row = self._active(db, lease, now)
            expires = max(row["lease_until"], now + length)
            db.execute("UPDATE research_jobs SET lease_until=? WHERE job_id=?",
                       (expires, lease.job_id))
            return self._lease(row, lease.token, lease.generation, expires)

    def checkpoint(self, lease, checkpoint_sha256):
        _match(_HASH, checkpoint_sha256, "checkpoint SHA-256")
        with self._transaction() as db:
            now = self._now()
            row = self._active(db, lease, now)
            if row["checkpoint_sha256"] == checkpoint_sha256:
                return
            db.execute("UPDATE research_jobs SET checkpoint_sha256=? WHERE job_id=?",
                       (checkpoint_sha256, lease.job_id))
            self._audit(db, lease.job_id, lease.generation, "checkpoint", now)

    def complete(self, lease, result_sha256):
        """Publish once; accept an exact retry by the original committing worker.

        A lost response after COMMIT must not require recomputing the job.
        The durable receipt keeps a digest, never the authority token itself.
        Expired/replaced workers and divergent results cannot reuse it.
        """
        _match(_HASH, result_sha256, "result SHA-256")
        if not isinstance(lease, Lease):
            raise TypeError("a lease is required")
        token_digest = sha256(lease.token.encode("ascii")).hexdigest()
        with self._transaction() as db:
            existing = db.execute("""SELECT c.generation,c.token_digest,j.result_sha256
                FROM research_job_completion c JOIN research_jobs j USING(job_id)
                WHERE c.job_id=? AND j.state='completed'""", (lease.job_id,)).fetchone()
            if existing is not None:
                if (existing["generation"] == lease.generation
                        and compare_digest(existing["token_digest"], token_digest)
                        and compare_digest(existing["result_sha256"], result_sha256)):
                    return
                raise StaleLease("published completion does not match this lease/result")
            now = self._now()
            self._active(db, lease, now)
            db.execute("""UPDATE research_jobs SET state='completed', result_sha256=?,
                lease_token=NULL, lease_until=NULL WHERE job_id=?""", (result_sha256,lease.job_id))
            db.execute("INSERT INTO research_job_completion VALUES(?,?,?)",
                       (lease.job_id, lease.generation, token_digest))
            self._audit(db, lease.job_id, lease.generation, "completed", now)

    def fail(self, lease, *, retryable=True):
        if type(retryable) is not bool:
            raise TypeError("retryable must be boolean")
        with self._transaction() as db:
            now = self._now()
            row = self._active(db, lease, now)
            state = "queued" if retryable and row["generation"] < row["max_attempts"] else "failed"
            db.execute("UPDATE research_jobs SET state=?,lease_token=NULL,lease_until=NULL "
                       "WHERE job_id=?", (state, lease.job_id))
            self._audit(db, lease.job_id, lease.generation, "worker_" + state, now)
            return state

    def stop(self, job_id):
        _match(_HASH, job_id, "job ID")
        with self._transaction() as db:
            row = db.execute("SELECT state,generation FROM research_jobs WHERE job_id=?",
                             (job_id,)).fetchone()
            if row is None:
                raise KeyError("unknown job")
            if row["state"] not in ("queued", "running"):
                return False
            now = self._now()
            db.execute("UPDATE research_jobs SET state='stopped',lease_token=NULL,lease_until=NULL "
                       "WHERE job_id=?", (job_id,))
            self._audit(db, job_id, row["generation"], "operator_stopped", now)
            return True

    def status(self, job_id):
        _match(_HASH, job_id, "job ID")
        with self._transaction() as db:
            row = db.execute("SELECT * FROM research_jobs WHERE job_id=?", (job_id,)).fetchone()
            if row is None:
                return None
            status = dict(row)
            status.pop("lease_token")
            status["lease_expired"] = (row["state"] == "running"
                                      and row["lease_until"] <= self._now())
            return status

    def audit(self, job_id):
        _match(_HASH, job_id, "job ID")
        with self._transaction() as db:
            return [dict(row) for row in db.execute(
                "SELECT generation,event,at FROM research_job_audit WHERE job_id=? ORDER BY event_id",
                (job_id,))]

    def run_one(self, handlers, lease_seconds=60):
        """Run one trusted local handler outside the DB transaction.

        Handler(lease) returns the digest of an immutable result already
        written to its own artifact store. Handlers must verify supplied
        digests and renew/checkpoint cooperatively. A crash can re-run
        computation; only the current lease is allowed to publish its digest.
        """
        if not handlers or any(kind not in _KINDS or not callable(handler)
                               for kind, handler in handlers.items()):
            raise ValueError("only trusted registered handlers are allowed")
        lease = self.claim(lease_seconds, kinds=handlers)
        if lease is None:
            return None
        try:
            self.complete(lease, handlers[lease.kind](lease))
        except StaleLease:
            raise
        except Exception:
            try:
                self.fail(lease)
            except StaleLease:
                pass
            raise
        return lease.job_id
