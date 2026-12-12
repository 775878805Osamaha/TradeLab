"""Local owner-configured APScheduler dispatcher for immutable development jobs.

APScheduler drives wakeups and computes Asia/Aden cron times. This module's
SQLite cursor is the durable schedule store; the APScheduler interval job itself
is recreated at startup. This rechecks an identical development dataset, not new evidence or a final holdout.
It does not deliver reports, ingest a live feed, or
run paper/real orders. Workers are started separately with local_worker.py.
"""
import argparse
from contextlib import contextmanager
from datetime import datetime, timedelta, timezone
from hashlib import sha256
import json
from pathlib import Path
import re
import signal
import sqlite3
from threading import Event
from zoneinfo import ZoneInfo

from apscheduler.schedulers.background import BackgroundScheduler
from apscheduler.triggers.cron import CronTrigger

from local_worker import LocalLab

UTC = timezone.utc
ADEN = ZoneInfo("Asia/Aden")
_NAME = re.compile(r"[a-z][a-z0-9_-]{0,47}\Z")
_ACTIVE = {"queued", "running"}
_MAX_SCHEDULES = 24


def _utc(dt):
    if not isinstance(dt, datetime) or dt.utcoffset() is None:
        raise ValueError("timezone-aware datetime required")
    return dt.astimezone(UTC)


def _cron(hour, minute):
    if isinstance(hour, bool) or not (
        hour == "*" or isinstance(hour, int) and 0 <= hour <= 23
    ):
        raise ValueError("hour must be * or 0–23")
    if type(minute) is not int or not 0 <= minute <= 59:
        raise ValueError("minute must be 0–59")
    return CronTrigger(hour=hour, minute=minute, second=0, timezone=ADEN)


def _request_id(name, slot):
    key = sha256(f"tradelab.research.schedule.v1/{name}/{slot}".encode()).hexdigest()
    return f"schedule:{key}"


def _queue_job_id(request_id):
    # Same deterministic identity as jobs.JobQueue.enqueue.
    return sha256(("tradelab.research-job.v1\0" + request_id).encode()).hexdigest()


def _fire(cron, when):
    return _utc(cron.get_next_fire_time(None, when))


class ResearchSchedule:
    def __init__(self, root, *, clock=None):
        self.lab = LocalLab(root)
        self.path = self.lab.root / "schedules.sqlite"
        self.clock = clock or (lambda: datetime.now(UTC))
        with self._write() as db:
            db.execute("""CREATE TABLE IF NOT EXISTS schedules_v1 (
                name TEXT PRIMARY KEY, hour TEXT NOT NULL, minute INTEGER NOT NULL,
                grace INTEGER NOT NULL, plan_json TEXT NOT NULL, next_due INTEGER NOT NULL,
                enabled INTEGER NOT NULL DEFAULT 1, last_job_id TEXT
            )""")
            db.execute("""CREATE TABLE IF NOT EXISTS schedule_outbox_v1 (
                name TEXT PRIMARY KEY, slot INTEGER NOT NULL
            )""")
            db.execute("""CREATE TABLE IF NOT EXISTS schedule_audit_v1 (
                seq INTEGER PRIMARY KEY, name TEXT NOT NULL, slot INTEGER NOT NULL,
                event TEXT NOT NULL, job_id TEXT, observed TEXT NOT NULL
            )""")

    @contextmanager
    def _write(self):
        db = sqlite3.connect(self.path, isolation_level=None, timeout=10)
        db.row_factory = sqlite3.Row
        try:
            db.execute("PRAGMA synchronous=FULL")
            db.execute("BEGIN IMMEDIATE")
            yield db
            db.execute("COMMIT")
        except BaseException:
            if db.in_transaction:
                db.execute("ROLLBACK")
            raise
        finally:
            db.close()

    def register(self, name, seed_job_id, *, hour, minute, grace=300):
        """Pin a previously audited development job, never a mutable file path."""
        if not isinstance(name, str) or not _NAME.fullmatch(name):
            raise ValueError("invalid schedule name")
        cron = _cron(hour, minute)
        if type(grace) is not int or not 1 <= grace <= 900:
            raise ValueError("misfire grace must be 1–900 seconds")
        seed = self.lab.queue.status(seed_job_id)
        if not seed or seed["kind"] != "development" or seed["state"] != "completed":
            raise ValueError("a completed audited development seed job is required")
        spec = ("provider", "symbol", "timeframe", "input_sha256", "receipt_sha256", "max_attempts")
        plan = json.dumps({k: seed[k] for k in spec}, sort_keys=True)
        self.lab.get(seed["input_sha256"])
        self.lab.get(seed["receipt_sha256"], max_bytes=512000)
        when = _utc(self.clock())
        with self._write() as db:
            row = db.execute("SELECT * FROM schedules_v1 WHERE name=?", (name,)).fetchone()
            if row:
                if (row["hour"], row["minute"], row["grace"], row["plan_json"]) != (
                    str(hour), minute, grace, plan
                ):
                    raise ValueError("schedule already exists with a different immutable configuration")
                return self._public(row)
            if db.execute("SELECT count(*) FROM schedules_v1").fetchone()[0] >= _MAX_SCHEDULES:
                raise ValueError("local schedule limit reached")
            db.execute("""INSERT INTO schedules_v1
                (name,hour,minute,grace,plan_json,next_due) VALUES(?,?,?,?,?,?)""",
                (name, str(hour), minute, grace, plan, int(_fire(cron, when).timestamp())))
            return self._public(db.execute("SELECT * FROM schedules_v1 WHERE name=?", (name,)).fetchone())

    @staticmethod
    def _public(row):
        return {"mode": "immutable_development_recheck", **{k: row[k] for k in (
            "name", "hour", "minute", "grace", "next_due", "enabled", "last_job_id")}}

    @staticmethod
    def _audit(db, name, slot, tag, job, now):
        db.execute("""INSERT INTO schedule_audit_v1(name,slot,event,job_id,observed)
           VALUES (?,?,?,?,?)""", (name, slot, tag, job, now.isoformat()))

    def status(self):
        with self._write() as db:
            return [self._public(r) for r in db.execute("SELECT * FROM schedules_v1 ORDER BY name")]

    def audit(self, name):
        with self._write() as db:
            return [dict(r) for r in db.execute(
                """SELECT name,slot,event,job_id,observed FROM schedule_audit_v1
                   WHERE name=? ORDER BY seq DESC LIMIT 100""", (name,))]

    def set_enabled(self, name, enabled):
        """Local owner control. Resumption does not replay slots while paused."""
        if type(enabled) is not bool:
            raise ValueError("enabled must be boolean")
        now = _utc(self.clock())
        with self._write() as db:
            row = db.execute("SELECT * FROM schedules_v1 WHERE name=?", (name,)).fetchone()
            if not row:
                raise ValueError("unknown schedule")
            if bool(row["enabled"]) == enabled:
                return
            hour = row["hour"] if row["hour"] == "*" else int(row["hour"])
            next_due = int(_fire(_cron(hour, row["minute"]), now + timedelta(microseconds=1)).timestamp())
            db.execute("UPDATE schedules_v1 SET enabled=?,next_due=? WHERE name=?", (int(enabled), next_due, name))
            self._audit(db, name, next_due, "resumed" if enabled else "paused", None, now)

    def _drain_outbox(self, now):
        emitted = []
        with self._write() as db:
            rows = db.execute("""SELECT s.*, o.slot FROM schedule_outbox_v1 o
                JOIN schedules_v1 s ON o.name=s.name ORDER BY o.slot,o.name""").fetchall()
            for row in rows:
                name, slot = row["name"], row["slot"]
                request_id = _request_id(name, slot)
                identified = self.lab.queue.status(_queue_job_id(request_id))
                job = None
                if identified is not None:
                    job, event = identified["job_id"], "recovered_enqueue"
                elif not row["enabled"] or now.timestamp() - slot > row["grace"]:
                    event = "pending_slot_skipped"
                elif now.timestamp() < slot:
                    # A backward clock correction must not run a future slot.
                    continue
                else:
                    plan = json.loads(row["plan_json"])
                    # Separate database commits: the durable outbox retains
                    # this same slot even if enqueue commits before a crash.
                    job = self.lab.queue.enqueue(request_id, "development", **plan)
                    event = "enqueued"
                self._audit(db, name, slot, event, job, now)
                if job is not None:
                    db.execute("UPDATE schedules_v1 SET last_job_id=? WHERE name=?", (job, name))
                    emitted.append(job)
                db.execute("DELETE FROM schedule_outbox_v1 WHERE name=?", (name,))
        return emitted

    def tick(self, now=None):
        """Recover pending publications, then elect at most one new due slot."""
        now = _utc(now if now is not None else self.clock())
        emitted = self._drain_outbox(now)
        with self._write() as db:
            rows = db.execute("""SELECT * FROM schedules_v1 s
              WHERE enabled=1 AND next_due<=? AND NOT EXISTS
              (SELECT 1 FROM schedule_outbox_v1 o WHERE o.name=s.name)
              ORDER BY next_due,name""", (now.timestamp(),)).fetchall()
            for row in rows:
                name, due = row["name"], row["next_due"]
                hour = row["hour"] if row["hour"] == "*" else int(row["hour"])
                cron = _cron(hour, row["minute"])
                earliest = now - timedelta(seconds=row["grace"])
                slot = due
                if due < earliest.timestamp():
                    self._audit(db, name, due, "misfire_skipped", None, now)
                    # Jump, not a loop over days/months missed while offline.
                    slot = int(_fire(cron, earliest).timestamp())
                last_job_id = row["last_job_id"]
                if slot <= now.timestamp():
                    # Lock order is schedules.sqlite -> jobs.sqlite. Workers
                    # never open the schedule store (no reversed lock order).
                    last = self.lab.queue.status(last_job_id) if last_job_id else None
                    if last_job_id and (last is None or last["state"] in _ACTIVE):
                        self._audit(db, name, slot, "prior_job_not_terminal", last_job_id, now)
                    else:
                        db.execute("INSERT INTO schedule_outbox_v1 VALUES (?,?)", (name, slot))
                next_due = int(_fire(cron, now + timedelta(microseconds=1)).timestamp())
                db.execute("UPDATE schedules_v1 SET next_due=? WHERE name=?", (next_due, name))
        return emitted + self._drain_outbox(now)

    def dispatcher(self, *, seconds=15):
        if type(seconds) is not int or not 1 <= seconds <= 60:
            raise ValueError("dispatcher interval must be 1–60 seconds")
        runner = BackgroundScheduler(timezone=UTC)
        runner.add_job(self.tick, trigger="interval", seconds=seconds, id="tradelab-research-dispatch",
                       max_instances=1, coalesce=True, misfire_grace_time=60,
                       next_run_time=datetime.now(UTC))
        return runner


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", required=True, type=Path)
    cmds = parser.add_subparsers(dest="command", required=True)
    for action in ("audit", "pause", "resume"):
        cmds.add_parser(action).add_argument("name")
    for action in ("run", "tick", "status"):
        cmds.add_parser(action)
    reg = cmds.add_parser("register")
    reg.add_argument("name")
    reg.add_argument("seed_job")
    reg.add_argument("--hour", default="*")
    reg.add_argument("--minute", type=int, default=0)
    reg.add_argument("--grace", type=int, default=300)
    args = parser.parse_args()
    s = ResearchSchedule(args.root)
    if args.command == "register":
        hour = "*" if args.hour == "*" else int(args.hour)
        print(json.dumps(s.register(args.name, args.seed_job, hour=hour,
                                    minute=args.minute, grace=args.grace)))
    elif args.command in ("status", "tick"):
        print(json.dumps(getattr(s, args.command)()))
    elif args.command == "audit":
        print(json.dumps(s.audit(args.name)))
    elif args.command in ("pause", "resume"):
        s.set_enabled(args.name, args.command == "resume")
    else:
        stop = Event()
        signal.signal(signal.SIGTERM, lambda *_: stop.set())
        signal.signal(signal.SIGINT, lambda *_: stop.set())
        runner = s.dispatcher()
        runner.start()
        try:
            stop.wait()
        finally:
            runner.shutdown(wait=True)


if __name__ == "__main__":
    main()
