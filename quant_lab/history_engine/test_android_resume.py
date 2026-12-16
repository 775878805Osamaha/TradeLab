from datetime import datetime, timezone
from hashlib import sha256
from io import BytesIO
import os
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest import skipUnless
from unittest import TestCase
from zipfile import ZipFile

from history_engine.android_resume import resume_binance_archive
from history_engine.binance_archive import BinanceArchiveError, BinanceArchiveKey, MAX_ARCHIVE_BYTES

NOW = datetime(2026, 1, 1, tzinfo=timezone.utc)
KEY = BinanceArchiveKey("BTCUSDT", "1m", "daily", "2025-01-01")
FROM = 1735689600000000


def bundle():
    csv = []
    for i in range(1440):
        start = FROM + i * 60000000
        csv.append(f"{start},90,110,80,100,2,{start+59999999},30,1,1,2,0\n")
    dest = BytesIO()
    with ZipFile(dest,"w") as zip:
        zip.writestr(KEY.stem+".csv","".join(csv))
    return dest.getvalue()


BLOB = bundle()
PIN = sha256(BLOB).hexdigest()
CHECKSUM = f"{PIN} *{KEY.filename}".encode("ascii")
TAG = '"abcfed"'
BREAK_AT = 32768


class Response(BytesIO):

    def __init__(self, url, data, code, headers):
        super().__init__(data)
        self.url,self.code,self.headers = url,code,headers

    def geturl(self):
        return self.url

    def getcode(self):
        return self.code


class Origin:
    def __init__(self, *flags):
        self.calls = []
        self.flags = list(flags)

    def open(self, request, *, timeout):
        url = request.full_url
        headers = {k.lower():v for k,v in request.header_items()}
        self.calls.append((url,headers))
        if url == KEY.url + ".CHECKSUM":
            return Response(url,CHECKSUM,200,{})
        assert url == KEY.url
        flag = self.flags.pop(0) if self.flags else "ok"
        if "range" in headers:
            offset = int(headers["range"][6:-1])
            assert headers["if-range"] == TAG
            if flag == "restart":
                return Response(url,BLOB,200,{"ETag":TAG,"Content-Length":str(len(BLOB))})
            return Response(url,BLOB[offset:],206,{
                "ETag":'"changed"' if flag == "bad-tag" else TAG,
                "Content-Range":f"bytes {offset+(flag == 'bad-range')}-{len(BLOB)-1}/{len(BLOB)}",
                "Content-Length":str(len(BLOB)-offset),
            })
        return Response(url,BLOB[:BREAK_AT] if flag == "drop" else
                        BLOB[:-1]+b"z" if flag == "tamper" else BLOB,200,{
            "ETag": 'W/"weak"' if flag == "weak" else TAG,
            "Content-Length":str(MAX_ARCHIVE_BYTES+1 if flag == "oversize" else len(BLOB)),
        })


class AndroidArchiveResumeTest(TestCase):
    def setUp(self):
        self.dir = self.enterContext(TemporaryDirectory())
        self.path = Path(self.dir)/"public-archive-resume-v1"/"partial.zip"

    def open(self, origin, check=lambda:None):
        return resume_binance_archive(
            KEY,expected_sha256=PIN,now=NOW,check_cancelled=check,
            tls_context=None,work_directory=self.dir,opener=origin,
        )

    def test_interrupted_zip_survives_new_reader_then_range_seals(self):
        a = Origin("drop")
        with self.assertRaisesRegex(BinanceArchiveError,"incomplete"):
            with self.open(a):
                self.fail("partial source must not be issued")
        self.assertTrue(self.path.is_file())
        self.assertEqual(self.path.stat().st_size, BREAK_AT+512)
        self.assertEqual(self.path.stat().st_mode & 0o777, 0o600)
        b = Origin()
        with self.open(b) as verified:
            self.assertFalse(self.path.exists())
            self.assertEqual((verified.row_count,verified.sha256),(1440,PIN))
            self.assertEqual(len(tuple(verified.iter_rows())),1440)
        self.assertEqual(b.calls[1][1]["range"],f"bytes={BREAK_AT}-")


    def test_incomplete_read_keeps_bounded_partial_bytes_and_resumes_exact_offset(self):
        from http.client import IncompleteRead

        class ShortResponse(Response):
            def read1(self, size):
                raise IncompleteRead(super().read(min(size, BREAK_AT)), size)

        class PartialOrigin(Origin):
            def open(self, request, *, timeout):
                original = super().open(request, timeout=timeout)
                if request.full_url != KEY.url:
                    return original
                data = original.getvalue()
                original.close()
                return ShortResponse(original.url, data, original.code, original.headers)

        for offset in (0, BREAK_AT):
            origin = PartialOrigin()
            with self.assertRaisesRegex(BinanceArchiveError, "transfer interrupted"):
                with self.open(origin):
                    self.fail("incomplete response was published")
            if offset:
                self.assertEqual(origin.calls[1][1]["range"], f"bytes={offset}-")
            self.assertEqual(self.path.stat().st_size, 512 + offset + BREAK_AT)
        final = Origin()
        with self.open(final) as verified:
            self.assertEqual((verified.sha256, verified.row_count), (PIN, 1440))
            rows = tuple(verified.iter_rows())
        self.assertEqual(final.calls[1][1]["range"], f"bytes={2 * BREAK_AT}-")
        self.assertEqual((rows[0][0], rows[-1][0]), (FROM//1000, FROM//1000 + 1439*60000))
        self.assertFalse(self.path.exists())

    def test_oversize_incomplete_read_never_retains_prefix(self):
        from http.client import IncompleteRead

        class Oversize(Response):
            def read1(self, size):
                raise IncompleteRead(b"x" * (size + 1), size)

        class BadOrigin(Origin):
            def open(self, request, *, timeout):
                response = super().open(request, timeout=timeout)
                if request.full_url != KEY.url:
                    return response
                response.close()
                return Oversize(response.url, b"", response.code, response.headers)

        with self.assertRaisesRegex(BinanceArchiveError, "exceeds declared length"):
            with self.open(BadOrigin()):
                self.fail("malformed partial response was published")
        self.assertFalse(self.path.exists())

    @skipUnless(hasattr(os,"fork"),"requires Linux process-death simulation")
    def test_killed_process_resumes_written_prefix(self):
        class DyingResponse(Response):
            def read1(self, size):
                if self.tell() >= BREAK_AT:
                    os._exit(71)
                return self.read(min(size,BREAK_AT-self.tell()))

        class DyingOrigin(Origin):
            def open(self, request, *, timeout):
                if request.full_url == KEY.url:
                    return DyingResponse(KEY.url,BLOB,200,{
                        "ETag":TAG, "Content-Length":str(len(BLOB))})
                return super().open(request,timeout=timeout)

        pid = os.fork()
        if pid == 0:
            try:
                with self.open(DyingOrigin()):
                    os._exit(72)
            except BaseException:
                os._exit(73)
            os._exit(74)
        _, status = os.waitpid(pid,0)
        self.assertEqual(os.waitstatus_to_exitcode(status),71)
        self.assertEqual(self.path.stat().st_size,BREAK_AT+512)
        origin = Origin()
        with self.open(origin) as verified:
            self.assertEqual(verified.sha256,PIN)
        self.assertEqual(origin.calls[1][1]["range"],f"bytes={BREAK_AT}-")

    def test_range_wrong_validator_or_bounds_invalidates_stash(self):
        for mode in ("bad-tag","bad-range"):
            with self.assertRaises(BinanceArchiveError):
                with self.open(Origin("drop")):
                    self.fail()
            with self.assertRaisesRegex(BinanceArchiveError,"Range response changed"):
                with self.open(Origin(mode)):
                    self.fail()
            self.assertFalse(self.path.exists())

    def test_ignored_range_restarts_in_place_and_reverifies(self):
        with self.assertRaises(BinanceArchiveError):
            with self.open(Origin("drop")):
                self.fail()
        with self.open(Origin("restart")) as verified:
            self.assertEqual(verified.sha256,PIN)
            self.assertFalse(self.path.exists())

    def test_bad_pin_or_bound_does_not_publish_and_clears_stash(self):
        for mode in ("tamper","oversize"):
            with self.assertRaises(BinanceArchiveError):
                with self.open(Origin(mode)):
                    self.fail()
            self.assertFalse(self.path.exists())

    def test_weak_validator_uses_one_shot_verification(self):
        with self.open(Origin("weak")) as verified:
            self.assertEqual(verified.sha256,PIN)
            self.assertFalse(self.path.exists())

    def test_explicit_cancellation_clears_existing_partial(self):
        with self.assertRaises(BinanceArchiveError):
            with self.open(Origin("drop")):
                self.fail()
        self.assertTrue(self.path.exists())
        def cancel():
            raise ValueError("cancelled by user")
        with self.assertRaisesRegex(ValueError,"cancelled"):
            with self.open(Origin(),check=cancel):
                self.fail()
        self.assertFalse(self.path.exists())

    def test_symlink_target_untouched(self):
        self.path.parent.mkdir(mode=0o700)
        victim = Path(self.dir)/"other"
        victim.write_bytes(b"unchanged")
        self.path.symlink_to(victim)
        with self.assertRaises(OSError):
            with self.open(Origin()):
                self.fail()
        self.assertEqual(victim.read_bytes(),b"unchanged")

    def test_no_competing_spools_while_verified_archive_is_leased(self):
        with self.open(Origin()) as first:
            self.assertEqual(first.sha256,PIN)
            with self.assertRaisesRegex(BinanceArchiveError,"staging busy"):
                with self.open(Origin()):
                    self.fail()
