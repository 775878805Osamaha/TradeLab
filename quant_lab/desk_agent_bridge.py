"""Bounded application transport for the existing owner-local Desk journey.

The only market source is the host's admitted PreviewHistory. Requests carry
no file paths, market rows, authority, model credentials, or worker settings.
"""
from contextlib import contextmanager
import csv
from datetime import timedelta
import fcntl
from hashlib import sha256
from io import StringIO
import json
import os
from pathlib import Path
import re
import sqlite3
import stat
import sys
from tempfile import TemporaryDirectory
from threading import Event, Thread

import desk_agent_journey
from desk_research_analytics import project
from history_engine.backtest import BacktestCancelled, _owned_history_iterator, _owned_history_lease
from history_engine.preview import PreviewHistory
from history_engine.schema import SeriesKey, _row
from local_worker import LocalLab
from intent_backtest import read_report
from experiment_identity import read_record
from market_data import BINANCE_ARCHIVE_WINDOW, BINANCE_FRAMES, COLUMNS, EPOCH, FRAMES
from pipeline import canonical
from runtime_probe.worker import unique_object
from strategy_registry import _parameters

_ID = re.compile(r"[0-9a-f]{64}\Z")
_RANGES = {FRAMES[name] * 1000: name for name in BINANCE_FRAMES}
_MAX_LINE = 32768
_MAX_SOURCE = 24576
_MAX_JOBS = 32
_MIN_ROWS = 400
_MAX_ROWS = 2400
_SCOPE = {"provider", "venue", "symbol", "timeframe_ms", "start_ms", "end_ms"}
_AUTHORITY = {k: False for k in desk_agent_journey._BLOCKED}
_CLASSES = {"synthetic_test", "host_attributed_archive"}
_STATES = {"queued", "running", "paused", "complete", "blocked", "failed"}
_STAGES = {"admission", "snapshot", "pine", "agents", "comparison", "complete"}


class BridgeError(ValueError):
    pass


def _iso(ms):
    return (EPOCH + timedelta(milliseconds=ms)).isoformat()


def _hash(data):
    return sha256(data).hexdigest()


def _identity(value):
    if type(value) is not str or not _ID.fullmatch(value):
        raise BridgeError("invalid_request")
    return value


def _pin(args):
    if args.keys() != {"scope", "archive_sha256", "source", "inputs"}:
        raise BridgeError("invalid_request")
    scope, source, inputs = args["scope"], args["source"], args["inputs"]
    if (type(scope) is not dict or scope.keys() != _SCOPE
            or scope["provider"] != "binance" or scope["venue"] != "spot"
            or scope["symbol"] not in ("BTCUSDT", "ETHUSDT")
            or any(type(scope[k]) is not int for k in ("timeframe_ms", "start_ms", "end_ms"))
            or type(source) is not str or not 0 < len(source.encode()) <= _MAX_SOURCE
            or not source.startswith(("//@version=5\n", "//@version=6\n", "//@version=5\r\n", "//@version=6\r\n"))
            or "\0" in source or type(inputs) is not dict):
        raise BridgeError("invalid_request")
    try:
        _parameters(inputs)
    except ValueError:
        raise BridgeError("invalid_request") from None
    frame, start, end = (scope[k] for k in ("timeframe_ms", "start_ms", "end_ms"))
    if (frame not in _RANGES or not 0 < start < end <= 253402300799999
            or start % frame or end % frame or not _MIN_ROWS <= (end - start) // frame <= _MAX_ROWS):
        raise BridgeError("range_not_supported")
    _identity(args["archive_sha256"])
    return _hash(canonical(args).encode())


def _encode_rows(provider, args, stopped):
    scope = args["scope"]
    start, end, frame = (scope[k] for k in ("start_ms", "end_ms", "timeframe_ms"))
    if (provider is None or provider.symbol != scope["symbol"] or provider.timeframe_ms != frame
            or provider.archive_sha256 != args["archive_sha256"] or end > provider.closed_at_ms):
        raise BridgeError("archive_not_admitted")

    def check():
        if stopped():
            raise BacktestCancelled("research paused")

    output = StringIO(newline="")
    writer = csv.writer(output, lineterminator="\n")
    writer.writerow(COLUMNS)
    cursor = start
    with _owned_history_lease(provider.open_history(check)) as lease:
        if not lease.first_open_ms <= start < end <= lease.end_ms:
            raise BridgeError("archive_not_admitted")
        with _owned_history_iterator(iter(lease.iter_rows(start, end))) as rows:
            for row in rows:
                check()
                bar = _row(row, frame)
                if bar.open_ms != cursor or bar.end_ms > end or bar.volume is None:
                    raise BridgeError("archive_not_admitted")
                writer.writerow((_iso(bar.open_ms), _iso(bar.end_ms), *bar[2:]))
                cursor = bar.end_ms
    if cursor != end:
        raise BridgeError("archive_not_admitted")
    raw = output.getvalue().encode()
    meta = {"provider": "binance", "symbol": scope["symbol"], "timeframe": _RANGES[frame],
            "format": BINANCE_ARCHIVE_WINDOW, "extracted_at": _iso(end),
            "sha256": _hash(raw), "archive_sha256": args["archive_sha256"],
            "tick_size": provider.symbol_mintick}
    return raw, canonical(meta).encode(), (end - start) // frame


class DeskBridge:
    def __init__(self, lab, provider, data_classification, *, host_performance=False):
        self.lab, self.provider = lab, provider
        self.data_classification = data_classification
        self.host_performance = host_performance is True
        self.worker = None
        self.active = None
        self.cash_active = None
        self.stop = Event()
        with lab.queue._transaction() as db:
            db.execute("""CREATE TABLE IF NOT EXISTS app_desk_jobs_v1 (
              job TEXT PRIMARY KEY NOT NULL, args TEXT NOT NULL,
              state TEXT NOT NULL, stage TEXT NOT NULL, error TEXT,
              experiment TEXT, session TEXT, data_classification TEXT NOT NULL)""")
            # Process lock acquired before initialization. A worker lost during
            # a phase may restart that phase, never both before and after it.
            db.execute("UPDATE app_desk_jobs_v1 SET state='paused' WHERE state IN ('queued','running')")
            db.execute("""CREATE TABLE IF NOT EXISTS app_desk_cash_job_v2 (
              job TEXT PRIMARY KEY NOT NULL, state TEXT NOT NULL, error TEXT)""")
            db.execute("UPDATE app_desk_cash_job_v2 SET state='paused' WHERE state='running'")

    def _verify_intent(self, job, args, experiment):
        record = read_record(self.lab, experiment)
        if record is None:
            raise BridgeError("corrupt_state")
        strategy = self.lab.strategy_registry().get(record["strategy_revision_sha256"])
        plan = json.loads(self.lab.get(record["development_plan_sha256"], max_bytes=32768))
        audit = plan["receipt"]
        sample = args["scope"]
        if (strategy is None or strategy["strategy_id"] != "app-desk-" + job[:36]
                or strategy["source_sha256"] != _hash(args["source"].encode())
                or canonical(strategy["settings"]["parameters"]) != canonical(args["inputs"])
                or audit["sha256"] != record["development_data_sha256"]
                or audit["format"] != BINANCE_ARCHIVE_WINDOW
                or audit["provider"] != sample["provider"] or audit["symbol"] != sample["symbol"]
                or audit["scope"]["market"] != sample["venue"]
                or audit["scope"]["archive_sha256"] != args["archive_sha256"]
                or audit["timeframe"] != _RANGES[sample["timeframe_ms"]]
                or audit["first_open"] != _iso(sample["start_ms"]).replace("+00:00", "Z")
                or audit["last_close_exclusive"] != _iso(sample["end_ms"]).replace("+00:00", "Z")):
            raise BridgeError("corrupt_state")

    def _read(self, job, *, details=True):
        with self.lab.queue._transaction() as db:
            r = db.execute("SELECT * FROM app_desk_jobs_v1 WHERE job=?", (job,)).fetchone()
        if r is None:
            raise BridgeError("not_found")
        args = json.loads(r["args"], object_pairs_hook=unique_object)
        if (_pin(args) != job or canonical(args) != r["args"] or r["state"] not in _STATES
                or r["stage"] not in _STAGES or r["data_classification"] not in _CLASSES):
            raise BridgeError("corrupt_state")
        if details and r["experiment"] is not None:
            self._verify_intent(job, args, r["experiment"])
        session = r["session"]
        if details and session is None and r["experiment"] is not None:
            with self.lab.queue._transaction() as db:
                exists = db.execute("SELECT 1 FROM sqlite_master WHERE name='desk_agent_sessions_v1' "
                                    "AND type='table'").fetchone()
                candidates = db.execute("SELECT id FROM desk_agent_sessions_v1 WHERE intent=? LIMIT 2",
                                        (r["experiment"],)).fetchall() if exists else []
            if len(candidates) > 1:
                raise BridgeError("corrupt_state")
            session = candidates[0][0] if candidates else None
        journey = desk_agent_journey.read(self.lab, session) if details and session is not None else None
        if journey is not None and journey["session"]["context"]["experiment_sha256"] != r["experiment"]:
            raise BridgeError("corrupt_state")
        if details and r["state"] == "complete" and (not journey or journey["state"] != "complete"):
            raise BridgeError("corrupt_state")
        pine_report = read_report(self.lab, r["experiment"]) if details and r["experiment"] else None
        return {"intent": job, "state": r["state"], "scope": args["scope"], "stage": r["stage"],
                "archive_sha256": args["archive_sha256"], "source_sha256": _hash(args["source"].encode()),
                "data_classification": r["data_classification"], "error": r["error"], "journey": journey,
                "analytics": project(journey) if journey is not None else None,
                "pine_report": json.loads(pine_report["body"]) if pine_report is not None else None,
                **_AUTHORITY}

    def _launch(self, job):
        self.stop = Event()
        self.active = job
        self.cash_active = None
        self.worker = Thread(target=self._run, args=(job, self.stop.is_set), daemon=True)
        self.worker.start()

    def _running(self):
        return self.worker is not None and self.worker.is_alive()

    def _run(self, job, stopped):
        def mark(stage, state="running", error=None):
            with self.lab.queue._transaction() as db:
                db.execute("UPDATE app_desk_jobs_v1 SET state=?,stage=?,error=? WHERE job=?",
                           (state, stage, error, job))

        stage = "snapshot"
        try:
            mark(stage)
            with self.lab.queue._transaction() as db:
                r = db.execute("SELECT args,experiment,session FROM app_desk_jobs_v1 WHERE job=?", (job,)).fetchone()
            args, experiment, session = json.loads(r[0]), r[1], r[2]
            if _pin(args) != job:
                raise BridgeError("corrupt_state")
            if experiment is None:
                raw, meta, count = _encode_rows(self.provider, args, stopped)
                if stopped():
                    raise BacktestCancelled("research paused")
                with TemporaryDirectory(prefix=".admit-", dir=self.lab.root) as d:
                    dest = Path(d)
                    data_file, manifest = dest / "data.csv", dest / "manifest.json"
                    for path, blob in ((data_file, raw), (manifest, meta)):
                        fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_CLOEXEC, 0o600)
                        with os.fdopen(fd, "wb") as staged:
                            staged.write(blob)
                    # Represent only the already selected development tape.
                    # No additional bars are read or designated as Holdout.
                    seed = self.lab.enqueue_development("app-desk-" + job, data_file, manifest, (count * 5 + 3) // 4)
                revision = self.lab.strategy_registry().freeze(
                    "app-desk-" + job[:36], args["source"], args["inputs"],
                    engine_version="app-desk-v1", author="owner")["revision_sha256"]
                experiment = self.lab.record_development_intent(revision, seed)["experiment_sha256"]
                with self.lab.queue._transaction() as db:
                    db.execute("UPDATE app_desk_jobs_v1 SET experiment=? WHERE job=?", (experiment, job))
            self._verify_intent(job, args, experiment)
            if stopped():
                raise BacktestCancelled("research paused")
            stage = "pine"
            mark(stage)
            def progress(value):
                nonlocal stage
                stage = value
                mark(stage)
            # If a process was killed while its first session ran, recover the
            # persisted rounds instead of competing with that session's ID.
            if session is None:
                with self.lab.queue._transaction() as db:
                    exists = db.execute("SELECT 1 FROM sqlite_master WHERE name='desk_agent_sessions_v1' "
                                        "AND type='table'").fetchone()
                    candidates = db.execute("SELECT id FROM desk_agent_sessions_v1 WHERE intent=? LIMIT 2",
                                            (experiment,)).fetchall() if exists else []
                if len(candidates) > 1:
                    raise BridgeError("corrupt_state")
                session = candidates[0][0] if candidates else None
            journey = desk_agent_journey.run(self.lab, experiment, resume=session,
                                            cancelled=stopped, progress=progress)
            session = journey["session"]["session_sha256"]
            with self.lab.queue._transaction() as db:
                db.execute("UPDATE app_desk_jobs_v1 SET session=? WHERE job=?", (session, job))
            if journey["state"] == "complete":
                mark("complete", "complete")
            elif stopped() or journey["state"] in {"session_cancelled", "session_timed_out"}:
                mark(stage, "paused")
            elif journey.get("retry_reason") in {"worker_busy", "comparison_deadline"}:
                mark(stage, "paused", journey["retry_reason"])
            else:
                mark(stage, "blocked", "comparison_unavailable")
        except BacktestCancelled:
            mark(stage, "paused")
        except BridgeError as error:
            mark(stage, "blocked", str(error))
        except ValueError:
            mark(stage, "paused" if stopped() else "blocked", None if stopped() else "evidence_rejected")
        except Exception:
            mark(stage, "failed", "worker_failed")

    def _cash_intent(self, job):
        # A raw experiment hash is not a mobile job identifier. Check the
        # completed original scoped receipt and immutable input before reuse.
        existing = self._read(job)
        if existing["state"] != "complete":
            raise BridgeError("cash_requires_completed_job")
        with self.lab.queue._transaction() as db:
            return db.execute("SELECT experiment FROM app_desk_jobs_v1 WHERE job=?", (job,)).fetchone()[0]

    def _cash_state(self, job, state, error=None):
        with self.lab.queue._transaction() as db:
            db.execute("""INSERT INTO app_desk_cash_job_v2 (job,state,error) VALUES (?,?,?)
                          ON CONFLICT(job) DO UPDATE SET state=excluded.state,error=excluded.error""",
                       (job, state, error))

    def _cash_worker(self, job, experiment, stopped):
        from desk_cash_comparison import run
        try:
            run(self.lab, experiment, cancelled=stopped)
            self._cash_state(job, "complete")
        except BacktestCancelled:
            self._cash_state(job, "paused", None if stopped() else "cash_deadline")
        except Exception:
            self._cash_state(job, "failed", "cash_evidence_unavailable")

    def _cash(self, op, args):
        from desk_cash_comparison import ledger_page, read
        page = op == "cash_ledger"
        expected = {"intent", "arm", "kind", "offset", "limit"} if page else {"intent"}
        if args.keys() != expected:
            raise BridgeError("invalid_request")
        job = _identity(args["intent"])
        experiment = self._cash_intent(job)
        if page:
            return {**ledger_page(self.lab, experiment, args["arm"], args["kind"],
                                  args["offset"], args["limit"]), "intent": job,
                    "experiment_sha256": experiment}
        with self.lab.queue._transaction() as db:
            row = db.execute("SELECT state,error FROM app_desk_cash_job_v2 WHERE job=?", (job,)).fetchone()
        # The worker publishes the report before writing its terminal state.
        # Observe the state first: reading an absent report before a concurrent
        # completion otherwise yields a false corrupt_state during polling.
        report = read(self.lab, experiment)
        state, error = (row["state"], row["error"]) if row else ("not_started", None)
        if report is not None:
            state, error = "complete", None
        elif state == "complete" or state not in {"not_started", "running", "paused", "failed"}:
            raise BridgeError("corrupt_state")
        if op == "cash_pause" and state == "running" and self.cash_active == job and self._running():
            self.stop.set()
        if op == "cash_start" and state in {"not_started", "paused", "failed"}:
            if self._running():
                raise BridgeError("worker_busy")
            self.stop = Event()
            self.active, self.cash_active = None, job
            state, error = "running", None
            self._cash_state(job, state)
            self.worker = Thread(target=self._cash_worker, args=(job, experiment, self.stop.is_set), daemon=True)
            self.worker.start()
        return {"intent": job, "state": state, "error": error, "cash_comparison": report, **_AUTHORITY}

    def _cash_performance(self, args):
        if not self.host_performance:
            raise BridgeError("invalid_request")
        from desk_cash_comparison import read, verify_quantstats_equity
        if args.keys() != {"intent", "arm"} or args["arm"] not in ("zero", "single", "multi"):
            raise BridgeError("invalid_request")
        job, arm = _identity(args["intent"]), args["arm"]
        if self._running():
            raise BridgeError("worker_busy")
        experiment = self._cash_intent(job)
        report = read(self.lab, experiment)
        if report is None:
            raise BridgeError("cash_requires_completed_job")
        index = next(r for r in report["forward"] if r["arm"] == arm)
        if index["status"] == "abstained":
            result = {"status": "abstained", "reason": "no_strategy_selected"}
        else:
            try:
                result = verify_quantstats_equity(self.lab, experiment, arm)
            except (ImportError, RuntimeError):
                result = {"status": "unavailable", "reason": "quantstats_profile_not_installed"}
        return {**result, "intent": job, "arm": arm, "experiment_sha256": experiment,
                "ledger_sha256": index["ledger_sha256"], "host_only": True,
                "risk_approval": False, **_AUTHORITY}

    def submit(self, op, args):
        if op == "cash_performance":
            return self._cash_performance(args)
        if op in {"cash_start", "cash_read", "cash_pause", "cash_ledger"}:
            return self._cash(op, args)
        if op == "provider_ollama_index":
            if args or not self.host_performance:
                raise BridgeError("invalid_request")
            if self._running():
                raise BridgeError("worker_busy")
            from desk_ollama_index import probe_local_ollama
            return probe_local_ollama()
        if op == "provider_status" and not args:
            from desk_provider_controls import provider_status
            return provider_status()
        if op in {"provider_draft_read", "provider_draft_save"}:
            from desk_provider_controls import provider_draft, validate_draft
            if op == "provider_draft_read" and args:
                raise BridgeError("invalid_request")
            try:
                if op == "provider_draft_read":
                    return provider_draft(self.lab.queue)
                validate_draft(args)
                if not self.host_performance:
                    raise BridgeError("provider_model_unverified")
                if self._running():
                    raise BridgeError("worker_busy")
                current = provider_draft(self.lab.queue)
                if current["revision"] != args["revision"]:
                    raise BridgeError("invalid_request")
                from desk_ollama_index import probe_local_ollama
                observation = probe_local_ollama()
                if (observation["status"] != "available"
                        or args["model"] not in observation["models"]):
                    raise BridgeError("provider_model_unverified")
                return provider_draft(self.lab.queue, args)
            except BridgeError:
                raise
            except (ValueError, sqlite3.Error):
                raise BridgeError("invalid_request") from None
        if op == "catalog" and not args:
            provider = self.provider
            if provider is None:
                raise BridgeError("archive_not_admitted")
            try:
                coverage = provider.execute("deep_backtest_coverage", {"scope": {
                    "provider": "binance", "venue": "spot", "symbol": provider.symbol,
                    "timeframe_ms": provider.timeframe_ms}})["coverage"]
            except (ValueError, OSError, RuntimeError):
                raise BridgeError("archive_not_admitted") from None
            return {"archive": {**coverage, "data_classification": self.data_classification,
                                "min_run_bars": _MIN_ROWS, "max_run_bars": _MAX_ROWS}}
        if op == "list" and not args:
            with self.lab.queue._transaction() as db:
                jobs = db.execute("SELECT job FROM app_desk_jobs_v1 ORDER BY rowid DESC LIMIT ?",
                                  (_MAX_JOBS,)).fetchall()
            return {"jobs": [self._read(row[0], details=False) for row in jobs]}
        if op == "start":
            job = _pin(args)
            if self.provider is None:
                raise BridgeError("archive_not_admitted")
            with self.lab.queue._transaction() as db:
                exists = db.execute("SELECT 1 FROM app_desk_jobs_v1 WHERE job=?", (job,)).fetchone()
                if not exists:
                    if self._running():
                        raise BridgeError("worker_busy")
                    if db.execute("SELECT count(*) FROM app_desk_jobs_v1").fetchone()[0] >= _MAX_JOBS:
                        raise BridgeError("session_quota")
                    db.execute("INSERT INTO app_desk_jobs_v1 VALUES (?,?,?,?,NULL,NULL,NULL,?)",
                               (job, canonical(args), "queued", "admission", self.data_classification))
            if not exists:
                self._launch(job)
            return self._read(job)
        if op not in {"read", "resume", "pause"} or args.keys() != {"intent"}:
            raise BridgeError("invalid_request")
        job = _identity(args["intent"])
        current = self._read(job)
        if op == "pause" and self.active == job and self._running():
            self.stop.set()
        if op == "resume" and current["state"] == "paused":
            if self._running():
                raise BridgeError("worker_busy")
            with self.lab.queue._transaction() as db:
                db.execute("UPDATE app_desk_jobs_v1 SET state='queued',error=NULL WHERE job=?", (job,))
            self._launch(job)
        return current if op == "read" else self._read(job)

    def serve(self, incoming, outgoing):
        try:
            while raw := incoming.readline(_MAX_LINE + 1):
                if len(raw) > _MAX_LINE or not raw.endswith(b"\n"):
                    break   # Never treat a suffix as another request.
                request_id = None
                try:
                    req = json.loads(raw, object_pairs_hook=unique_object,
                                     parse_constant=_reject_constant)
                    if type(req) is not dict or type(req.get("id")) is not int or not 0 <= req["id"] < 2**31:
                        raise BridgeError("invalid_request")
                    request_id = req.pop("id")
                    op = req.pop("op", None)
                    if type(op) is not str:
                        raise BridgeError("invalid_request")
                    response = {"id": request_id, "result": self.submit(op, req)}
                except BridgeError as error:
                    response = {"id": request_id, "error": str(error)}
                except (OSError, sqlite3.Error):
                    response = {"id": request_id, "error": "store_unavailable"}
                except (ValueError, RecursionError, OverflowError, TypeError, KeyError, AttributeError):
                    response = {"id": request_id, "error": "invalid_or_corrupt_evidence"}
                body = canonical(response).encode() + b"\n"
                outgoing.write(body if len(body) <= _MAX_LINE else
                               canonical({"id": request_id, "error": "response_quota"}).encode() + b"\n")
                outgoing.flush()
        finally:
            self.stop.set()
            if self._running():
                self.worker.join()


@contextmanager
def prepared(root, provider, data_classification="host_attributed_archive", *,
             lab_factory=LocalLab, host_performance=False):
    if data_classification not in _CLASSES:
        raise ValueError("invalid archive classification")
    root = Path(root)
    root.mkdir(mode=0o700, parents=True, exist_ok=True)
    directory = os.open(root, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW | os.O_CLOEXEC)
    try:
        meta = os.fstat(directory)
        if meta.st_uid != os.getuid() or meta.st_mode & 0o077:
            raise ValueError("invalid worker directory")
        lease = os.open(".desk-app.lock", os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW | os.O_CLOEXEC,
                        0o600, dir_fd=directory)
        try:
            mode = os.fstat(lease)
            if not stat.S_ISREG(mode.st_mode) or mode.st_mode & 0o077 or mode.st_uid != os.getuid():
                raise ValueError("invalid worker lock")
            fcntl.flock(lease, fcntl.LOCK_EX | fcntl.LOCK_NB)
            yield DeskBridge(lab_factory(root), provider, data_classification,
                             host_performance=host_performance)
        finally:
            os.close(lease)
    finally:
        os.close(directory)


def _load_config(path):
    fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    with os.fdopen(fd, "rb") as stream:
        meta = os.fstat(stream.fileno())
        if not stat.S_ISREG(meta.st_mode) or meta.st_uid != os.getuid() or meta.st_mode & 0o077:
            raise ValueError("worker provision must be private")
        raw = stream.read(4097)
    if len(raw) > 4096:
        raise ValueError("invalid worker provision")
    config = json.loads(raw, object_pairs_hook=unique_object)
    if type(config) is not dict:
        raise ValueError("invalid worker provision")
    classification = config.pop("data_classification", "host_attributed_archive")
    if (classification not in _CLASSES
            or config.keys() != {"path", "secret", "symbol", "timeframe_ms", "archive_sha256", "closed_at_ms", "tick_size"}
            or not Path(config["path"]).is_absolute()):
        raise ValueError("invalid worker provision")
    return PreviewHistory.from_sealed(config["path"], secret=bytes.fromhex(_identity(config["secret"])),
        series=SeriesKey("binance", config["symbol"], config["timeframe_ms"]),
        manifest_sha256=_identity(config["archive_sha256"]), closed_at_ms=config["closed_at_ms"],
        symbol_mintick=config["tick_size"]), classification


def _reject_constant(_):
    raise ValueError("non-finite request")


def main():
    import argparse
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", required=True)
    parser.add_argument("--archive-config", required=True)
    args = parser.parse_args()
    os.umask(0o077)
    try:
        provider, classification = _load_config(args.archive_config)
        with prepared(args.root, provider, classification,
                      host_performance=sys.platform == "linux" and not hasattr(sys, "getandroidapilevel")) as bridge:
            bridge.serve(sys.stdin.buffer, sys.stdout.buffer)
    except (ValueError, OSError, TypeError, sqlite3.Error):
        parser.exit(2, "Research worker unavailable\n")


if __name__ == "__main__":
    main()
