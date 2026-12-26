"""Host storage/recovery tests for the Python half of Android research (no APK)."""
from contextlib import contextmanager
from io import BytesIO
import json
import os
from pathlib import Path
import select
import sqlite3
import subprocess
import sys
from tempfile import TemporaryDirectory
from unittest import TestCase, mock

import desk_agent_android as mobile
import runtime_probe.android_preview_replay as approved
from test_desk_agent_bridge import provision, wait
from desk_agent_bridge import BridgeError


class MobileDeskStoreTest(TestCase):
    def setUp(self):
        self.temp = Path(self.enterContext(TemporaryDirectory()))
        parent = self.temp / "no_backup"
        parent.mkdir()
        parent.chmod(0o771)  # Framework's Android 13 default.
        self.home = parent / mobile.ROOT_NAME

    @contextmanager
    def loop(self, incoming, outgoing):
        with TemporaryDirectory(dir=self.temp) as files:
            with open(Path(files) / "incoming", "w+b") as inp, open(Path(files) / "outgoing", "w+b") as out:
                inp.write(incoming)
                inp.seek(0)
                with mobile.prepare_fixed(str(self.home), inp.fileno(), out.fileno()) as run:
                    yield run
                self.assertFalse(inp.closed)
                self.assertFalse(out.closed)
                out.seek(0)
                outgoing.write(out.read())

    def mount(self):
        source = self.temp / "fixtures"
        source.mkdir()
        config, args = provision(source)
        cfg = json.loads(config.read_bytes())
        history = self.home.parent / "engineering33" / "trusted-history-v1"
        history.mkdir(parents=True, mode=0o700)
        data = history / "archive.tlh"
        source.joinpath("test.tlh").rename(data)
        data.chmod(0o600)
        meta = history / "approved.meta"
        anchor = bytes(range(32))  # Synthetic witness, not a production signing key.
        meta.write_bytes("\n".join([
            "TLANDROID1", cfg["symbol"], str(cfg["timeframe_ms"]), str(cfg["closed_at_ms"]),
            cfg["tick_size"], cfg["archive_sha256"], cfg["secret"], "0" * 64, str(data.stat().st_size),
        ]).encode() + b"\n" + anchor)
        meta.chmod(0o600)
        source.joinpath("tl_history_owner_sha256").write_bytes(anchor)
        self.enterContext(mock.patch.object(approved, "__file__", str(source / "anchor-module.py")))
        return args

    def test_admission_uses_fixed_signed_store_and_ignores_public_and_symlink(self):
        args = self.mount()
        reply = BytesIO()
        with self.loop(b'{"id":1,"op":"catalog"}\n', reply) as run:
            run()
        result = json.loads(reply.getvalue())["result"]["archive"]
        self.assertEqual(result["archive_sha256"], args["archive_sha256"])
        self.assertEqual(result["rows"], 400)
        hist = self.home.parent / "engineering33" / "trusted-history-v1"
        source = hist / "archive.tlh"
        source.rename(hist / "otherwise.tlh")
        source.symlink_to("otherwise.tlh")
        reply = BytesIO()
        with self.loop(b'{"id":1,"op":"catalog"}\n{"id":2,"op":"list"}\n', reply) as run:
            run()
        blocked, listed = map(json.loads, reply.getvalue().splitlines())
        self.assertEqual(blocked["error"], "archive_not_admitted")
        self.assertEqual(listed["result"], {"jobs": []})

    def test_owner_only_mobile_root_and_no_ipc_paths(self):
        reply = BytesIO()
        with self.loop(b'{"id":1,"op":"catalog","path":"/tmp/not-an-archive"}\n', reply) as run:
            run()
        self.assertEqual(json.loads(reply.getvalue())["error"], "invalid_request")
        self.assertEqual(self.home.stat().st_mode & 0o777, 0o700)
        self.assertEqual((self.home / "jobs.sqlite").stat().st_mode & 0o777, 0o600)
        with sqlite3.connect(self.home / "jobs.sqlite") as db:
            self.assertEqual(db.execute("PRAGMA journal_mode").fetchone(), ("wal",))
        unsafe = self.temp / "data"
        unsafe.mkdir()
        bad = self.home.with_name("wrong-research-root")
        bad.symlink_to(unsafe)
        with self.assertRaisesRegex(ValueError, "invalid mobile research host"):
            with mobile.prepare_fixed(str(bad), 0, 1):
                pass

    def test_recover_wal_commit_and_rollback_after_kill(self):
        self.home.mkdir(mode=0o700)
        p = subprocess.Popen([sys.executable, "-E", "-s", "-B", "-c", '''
import sqlite3, sys, time
from pathlib import Path
from desk_agent_android import _MobileLab
lab = _MobileLab(Path(sys.argv[1]))
db = sqlite3.connect(lab.queue.path, isolation_level=None)
db.execute("CREATE TABLE authored(v INTEGER)")
db.execute("INSERT INTO authored VALUES (7)")
db.execute("BEGIN IMMEDIATE")
db.execute("INSERT INTO authored VALUES (9)")
print("before-kill", flush=True)
time.sleep(60)
''', str(self.home)], cwd=Path(__file__).resolve().parent, stdout=subprocess.PIPE)
        try:
            self.assertTrue(select.select([p.stdout], [], [], 8)[0])
            self.assertEqual(p.stdout.readline().strip(), b"before-kill")
            self.assertTrue((self.home / "jobs.sqlite-wal").is_file())
        finally:
            p.kill()
            p.wait(timeout=5)
            p.stdout.close()
        out = BytesIO()
        with self.loop(b'{"id":1,"op":"list"}\n', out) as run:
            run()
        self.assertEqual(json.loads(out.getvalue())["result"]["jobs"], [])
        with sqlite3.connect(self.home / "jobs.sqlite") as db:
            self.assertEqual(db.execute("SELECT v FROM authored").fetchall(), [(7,)])
            self.assertEqual(db.execute("PRAGMA quick_check(1)").fetchone(), ("ok",))

    def test_mobile_report_reopens_with_missing_archive_and_rejects_tampered_receipt(self):
        from desk_agent_bridge import prepared

        args = self.mount()
        provider = mobile._history_for_home(self.home)
        with prepared(self.home, provider, lab_factory=mobile._MobileLab) as run:
            job = run.submit("start", args)["intent"]
            first = wait(run, job)
            self.assertEqual(first["state"], "complete")
            self.assertIs(first["execution_allowed"], False)
            self.assertEqual(run.submit("start", args), first)
            self.assertEqual(len(run.submit("list", {})["jobs"]), 1)
        provider = None  # Mobile can reopen a report without the mounted source.
        with prepared(self.home, provider, lab_factory=mobile._MobileLab) as run:
            self.assertEqual(run.submit("read", {"intent": job}), first)
            with run.lab.queue._transaction() as db:
                digest = db.execute("SELECT digest FROM desk_agent_journeys_v1").fetchone()[0]
        artifact = self.home / digest
        artifact.write_bytes(b"broken")
        for counted in (True, False):
            if not counted:
                artifact.unlink()
                os.mkfifo(artifact, 0o600)
            reply = BytesIO()
            request = json.dumps({"id": 1, "op": "read", "intent": job}).encode() + b"\n"
            with self.loop(request, reply) as run:
                run()
            self.assertEqual(json.loads(reply.getvalue())["error"], "invalid_or_corrupt_evidence")

    def test_quota_refuses_new_content_without_erasing_and_recovers_staging(self):
        self.home.mkdir(mode=0o700)
        stage = self.home / ".admit-a2b3c4d5"
        stage.mkdir(mode=0o700)
        sample = stage / "data.csv"
        sample.write_bytes(b"interrupted draft")
        sample.chmod(0o600)
        abandoned = self.home / ".desk-artifact-a2b3c4d5"
        abandoned.write_bytes(b"interrupted publication")
        abandoned.chmod(0o600)
        with mock.patch.object(mobile, "_MAX_ARTIFACT_BYTES", 15):
            lab = mobile._MobileLab(self.home)
            self.assertFalse(stage.exists())
            self.assertFalse(abandoned.exists())
            key = lab.put(b"existing report")
            self.assertEqual(lab.put(b"existing report"), key)
            with self.assertRaisesRegex(BridgeError, "artifact_quota"):
                lab.put(b"excess")
            self.assertEqual(lab.get(key, max_bytes=15), b"existing report")

    def test_enroll_legacy_research_store_and_reject_unknown_future_schema(self):
        from local_worker import LocalLab

        base = LocalLab(self.home)
        key = base.put(b"legacy immutable report")
        (self.home / "jobs.sqlite").chmod(0o600)
        with base.queue._transaction() as db:
            self.assertEqual(db.execute("PRAGMA user_version").fetchone()[0], 0)
            db.execute("CREATE TABLE retained(v INTEGER)")
            db.execute("INSERT INTO retained VALUES (71)")
        mobile_lab = mobile._MobileLab(self.home)
        with mobile_lab.queue._transaction() as db:
            self.assertEqual(db.execute("PRAGMA user_version").fetchone()[0], 1)
            self.assertEqual(db.execute("SELECT v FROM retained").fetchone()[0], 71)
            db.execute("PRAGMA user_version=17")
        self.assertEqual(mobile_lab.get(key), b"legacy immutable report")
        with self.assertRaisesRegex(ValueError, "unsupported mobile research store version"):
            mobile._MobileLab(self.home)
        self.assertEqual(mobile_lab.get(key), b"legacy immutable report")

    def test_invalid_database_does_not_reset(self):
        self.home.mkdir(mode=0o700)
        data = self.home / "jobs.sqlite"
        data.write_bytes(b"interrupted content, not a SQLite file")
        data.chmod(0o600)
        with self.assertRaises(sqlite3.DatabaseError):
            with mobile.prepare_fixed(str(self.home), 0, 1):
                pass
        self.assertEqual(data.read_bytes(), b"interrupted content, not a SQLite file")
