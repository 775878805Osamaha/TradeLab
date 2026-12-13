from contextlib import contextmanager
from datetime import datetime, timezone
from hashlib import sha256
from io import BytesIO
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest import TestCase
from zipfile import ZipFile

from history_engine.android_public import AndroidPublicWindows, FRAME_MS
from history_engine.binance_archive import BinanceArchiveKey, verify_binance_archive
from history_engine.on_demand import ArchiveCatalog, Review
from history_engine.schema import SeriesKey
from runtime_probe.android_preview_replay import PreviewReplayProtocol


NOW = datetime(2025, 4, 1, tzinfo=timezone.utc)
SYMBOL = "BTCUSDT"
FRAME = FRAME_MS
EPOCH = datetime(1970, 1, 1, tzinfo=timezone.utc)


def fixture(period):
    key = BinanceArchiveKey(SYMBOL, "1m", "daily", period)
    opened = (key.start_date - EPOCH.date()).days * 86_400_000
    lines = []
    for index in (0, 1, 3):
        start = (opened + index*FRAME) * 1000
        end = start + FRAME*1000-1
        lines.append(f"{start},90,110,80,100,2,{end},30,1,1,2,0\n")
    buf = BytesIO()
    with ZipFile(buf,"w") as zip:
        zip.writestr(key.stem+".csv","".join(lines))
    payload = buf.getvalue()
    pin = sha256(payload).hexdigest()
    return Review(key,pin,3),payload


def request(start, duration=1, **update):
    scope = dict(provider="binance",venue="spot",symbol=SYMBOL,timeframe_ms=FRAME,
                 start_ms=start,end_ms=start+duration*FRAME,closed_at_ms=start+duration*FRAME)
    scope.update(update)
    return dict(version=1,generation=0,command="public_history_window",scope=scope)


class AndroidPublicHistoryTest(TestCase):
    def setUp(self):
        tmp = TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.path = Path(tmp.name)
        (self.a, zip_a),(self.b, zip_b) = fixture("2025-01-01"),fixture("2025-02-01")
        self.quarantine = Review(BinanceArchiveKey(SYMBOL,"1m","monthly","2025-03"),None,0)
        self.tape = {self.a.archive:zip_a,self.b.archive:zip_b}
        self.downloads = []
        self.active = 0
        self.peak = 0
        self.tamper = False

        @contextmanager
        def downloader(key, *, expected_sha256, now, check_cancelled):
            self.downloads.append(key)
            checksum = f"{expected_sha256} *{key.filename}".encode("ascii")
            blob = self.tape[key]
            self.active += 1
            self.peak = max(self.peak,self.active)
            try:
                with verify_binance_archive(key,BytesIO(blob+b"x" if self.tamper else blob),
                        checksum,expected_sha256=expected_sha256,now=now,
                        check_cancelled=check_cancelled,spool_directory=self.path) as verified:
                    yield verified
            finally:
                self.active -= 1

        self.factory = lambda: AndroidPublicWindows(
            downloader=downloader, utc_now=lambda: NOW,
            catalog_factory=lambda _: ArchiveCatalog(SeriesKey("binance",SYMBOL,FRAME),
                                                      [self.a,self.b,self.quarantine]),
        )

    def protocol(self, component, *, enabled=True):
        directory = self.path/component
        directory.mkdir(mode=0o700)
        worker = PreviewReplayProtocol(directory, public_factory=self.factory if enabled else None)
        def cleanup():
            if worker._public_windows is not None:
                worker._public_windows.close()
            worker._preview_store.close()
        self.addCleanup(cleanup)
        return worker

    def test_authenticated_wire_deduplicates_zip_and_reports_exact_gap(self):
        worker = self.protocol("one")
        t = self.a.start_ms
        first = worker.handle(request(t,4))
        self.assertTrue(first["ok"],first)
        self.assertEqual([r[0] for r in first["public_window"]["rows"]],[t,t+FRAME,t+3*FRAME])
        self.assertEqual(first["public_window"]["gaps"],
                         [[t+2*FRAME,t+3*FRAME,"absent_in_verified_archive"]])
        self.assertTrue(worker.handle(request(t+FRAME))["ok"])
        self.assertEqual(self.downloads,[self.a.archive])
        # New reviewed editions replace the prior one before opening a new spool.
        self.assertTrue(worker.handle(request(self.b.start_ms))["ok"])
        self.assertEqual(self.downloads,[self.a.archive,self.b.archive])
        self.assertEqual((self.peak,self.active),(1,1))
        q = worker.handle(request(self.quarantine.start_ms))
        self.assertEqual(q["public_window"]["gaps"][0][2],"quarantined_period")
        self.assertEqual(len(self.downloads),2)
        worker._public_windows.close()
        self.assertEqual(self.active,0)

    def test_public_owner_lock_and_cancellation_are_fail_closed(self):
        one,two = self.protocol("one"),self.protocol("two")
        self.assertTrue(one.handle(request(self.a.start_ms))["ok"])
        other = two.handle(request(self.a.start_ms))
        self.assertEqual(other["error"]["message"],"busy")
        self.assertEqual(len(self.downloads),1)
        reply = one.handle(request(self.a.start_ms+FRAME),cancelled=lambda: self.active == 1)
        self.assertEqual(reply["error"]["message"],"cancelled")
        self.assertNotIn("public_window",reply)
        self.assertEqual(self.active,0)
        self.assertTrue(two.handle(request(self.b.start_ms))["ok"])
        self.assertEqual(self.peak,1)

    def test_unapproved_zip_or_private_field_returns_no_rows(self):
        worker = self.protocol("one")
        altered_scope = request(self.a.start_ms,url="https://example.invalid")
        invalid = (
            altered_scope,request(self.a.start_ms,129),
            request(int(NOW.timestamp())*1000),request(self.a.start_ms,symbol="XAUUSD"),
            request(self.a.start_ms)|{"generation":1},
            request(self.a.start_ms)|{"path":"./anything"},
        )
        for value in invalid:
            reply = worker.handle(value)
            self.assertFalse(reply["ok"])
            self.assertNotIn("public_window",reply)
        self.assertEqual(self.downloads,[])
        self.tamper = True
        self.assertFalse(worker.handle(request(self.a.start_ms))["ok"])
        self.assertEqual(self.active,0)

    def test_unenabled_host_keeps_signed_history_admission_separate(self):
        worker = self.protocol("disabled",enabled=False)
        self.assertFalse(worker.handle(request(self.a.start_ms))["ok"])
        reply = worker.handle(dict(version=1,generation=0,command="deep_backtest_coverage",
                                   scope={}))
        self.assertEqual(reply["error"]["message"],"trusted Android history is not mounted")
        self.assertEqual(self.downloads,[])
