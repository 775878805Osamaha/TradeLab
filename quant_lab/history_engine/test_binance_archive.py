from datetime import date, datetime, timezone
from hashlib import sha256
from io import BytesIO
from unittest import TestCase, mock
from zipfile import ZIP_DEFLATED, ZIP_STORED, ZipFile

from history_engine.binance_archive import (
    BinanceArchiveError, BinanceArchiveKey, download_binance_archive,
    verify_binance_archive,
)


NOW = datetime(2026, 12, 13, tzinfo=timezone.utc)
FIVE = 300_000


def row(open_ms, interval=FIVE, *, unit=1, price="9.9999999999900",
        high="10.01", low="9", close="10.0", volume="0.00000100",
        raw_close=None):
    return ",".join(map(str, (
        open_ms * unit, price, high, low, close, volume,
        (open_ms + interval) * unit - 1 if raw_close is None else raw_close,
        "10.0", 12, "0.00000040", "4.0", "0",
    ))).encode("ascii") + b"\r\n"


def package(key, rows, *, filename=None, extra=False, compress=ZIP_DEFLATED):
    out = BytesIO()
    with ZipFile(out, "w", compress) as archive:
        archive.writestr(filename or key.stem + ".csv", b"".join(rows))
        if extra:
            archive.writestr("other.csv", b"other")
    return out.getvalue()


def checksum(key, blob):
    return f"{sha256(blob).hexdigest()}  {key.filename}\n".encode("ascii")


def start(key):
    return (key.start_date - date(1970, 1, 1)).days * 86_400_000


class BinanceArchiveTests(TestCase):
    def test_exact_prices_and_half_open_time_on_both_sides_of_cutover(self):
        for bucket, period, unit in [
            ("daily", "2024-12-31", 1), ("monthly", "2024-12", 1),
            ("daily", "2025-01-01", 1000), ("monthly", "2025-01", 1000),
        ]:
            with self.subTest(period=period):
                key = BinanceArchiveKey("BTCUSDT", "5m", bucket, period)
                ms = start(key)
                blob = package(key, [row(ms, unit=unit), row(ms + 2 * FIVE, unit=unit)])
                with verify_binance_archive(key, BytesIO(blob), checksum(key, blob), now=NOW) as verified:
                    self.assertEqual(verified.row_count, 2)
                    self.assertEqual(verified.provenance_id, f"binance-spot-klines/{bucket}/{key.stem}")
                    self.assertEqual(verified.sha256, sha256(blob).hexdigest())
                    expected = (ms, ms + FIVE, "9.99999999999", "10.01", "9", "10", "0.000001")
                    self.assertEqual(list(verified.iter_rows()), [
                        expected,
                        (ms + 2 * FIVE, ms + 3 * FIVE, *expected[2:]),
                    ])

    def test_bad_archive_never_issues_an_iterator(self):
        key = BinanceArchiveKey("ETHUSDT", "5m", "daily", "2025-01-01")
        ms = start(key)
        good = row(ms, unit=1000)
        for bad in [
            row(ms + FIVE),  # Wrong date-specific unit in otherwise valid CSV.
            row(ms, unit=1000),  # Duplicate.
            row(ms - FIVE, unit=1000),
            row(ms + 86_400_000, unit=1000),
            row(ms + 1, unit=1000),
            row(ms + FIVE, unit=1000, raw_close=(ms + 2 * FIVE) * 1000),
            row(ms + FIVE, unit=1000, high="9"),
            row(ms + FIVE, unit=1000, price="1e0"),
            row(ms + FIVE, unit=1000, volume="-0.1"),
            row(ms + FIVE, unit=1000, low="9" * 65),
            b"x" * 1025,
            b"",
        ]:
            rows = [good, bad] if bad else []
            blob = package(key, rows)
            with self.assertRaises(BinanceArchiveError):
                with verify_binance_archive(key, BytesIO(blob), checksum(key, blob), now=NOW):
                    self.fail("archive with malformed row was issued")

    def test_taker_buy_volume_cannot_exceed_matching_candle_total(self):
        for period, unit in [("2024-12-31", 1), ("2025-01-01", 1000)]:
            key = BinanceArchiveKey("BTCUSDT", "5m", "daily", period)
            good = row(start(key), unit=unit)
            for base, quote, valid in [
                (b"0", b"0", True),
                (b"0.000001000", b"10.000", True),
                (b"0.00000100000000000000000000000000001", b"4.0", False),
                (b"0.00000040", b"10.000000000000000000000000000001", False),
            ]:
                with self.subTest(period=period, base=base, quote=quote):
                    final_fields = row(start(key) + FIVE, unit=unit).split(b",")
                    final_fields[9:11] = [base, quote]
                    blob = package(key, [good, b",".join(final_fields)])
                    if valid:
                        with verify_binance_archive(key, BytesIO(blob), checksum(key, blob), now=NOW) as verified:
                            self.assertEqual([r[0] for r in verified.iter_rows()], [start(key), start(key) + FIVE])
                    else:
                        with self.assertRaisesRegex(BinanceArchiveError, "taker-buy volume"):
                            with verify_binance_archive(key, BytesIO(blob), checksum(key, blob), now=NOW):
                                self.fail("malformed final row issued an archive")

    def test_manifest_bytes_must_name_same_archive_and_match_pinned_edition(self):
        key = BinanceArchiveKey("BTCUSDT", "5m", "daily", "2024-12-30")
        blob = package(key, [row(start(key))])
        sidecar = checksum(key, blob)
        for manifest in [
            sidecar.replace(b"BTCUSDT", b"ETHUSDT"),
            sidecar + sidecar,
            b"f" * 64 + b" " + key.filename.encode(),
            b"x" * 257,
        ]:
            with self.assertRaises(BinanceArchiveError):
                with verify_binance_archive(key, BytesIO(blob), manifest, now=NOW):
                    self.fail("wrong checksum accepted")
        with self.assertRaisesRegex(BinanceArchiveError, "edition"):
            with verify_binance_archive(
                key, BytesIO(blob), sidecar, now=NOW, expected_sha256="0" * 64,
            ):
                self.fail("changed pinned SHA accepted")

    def test_wrong_member_extra_member_crc_and_trailer_rejected(self):
        key = BinanceArchiveKey("BTCUSDT", "5m", "daily", "2024-12-30")
        rows = [row(start(key))]
        blob = package(key, rows, compress=ZIP_STORED)
        corrupt = blob.replace(b"9.999999", b"8.999999", 1)
        for invalid in [
            package(key, rows, filename="../" + key.stem + ".csv"),
            package(key, rows, extra=True), blob + b"trailer", corrupt,
        ]:
            # A matching outer digest does not legitimize bad ZIP content.
            with self.assertRaises(BinanceArchiveError):
                with verify_binance_archive(key, BytesIO(invalid), checksum(key, invalid), now=NOW):
                    self.fail("invalid ZIP accepted")

    def test_period_and_origin_rejected_before_network_or_disk_use(self):
        for fields in [
            ("XAUUSD", "5m", "daily", "2025-01-01"),
            ("BTCUSDT", "5M", "daily", "2025-01-01"),
            ("BTCUSDT", "5m", "daily", "../../x"),
            ("BTCUSDT", "5m", "daily", "20250101"),
            ("BTCUSDT", "5m", "monthly", "2025-13"),
            ("BTCUSDT", "5m", "weekly", "2025-01"),
        ]:
            with self.assertRaises(BinanceArchiveError):
                BinanceArchiveKey(*fields)
        for key in [
            BinanceArchiveKey("BTCUSDT", "5m", "daily", "2026-12-13"),
            BinanceArchiveKey("BTCUSDT", "5m", "monthly", "2026-12"),
        ]:
            with mock.patch("history_engine.binance_archive.build_opener") as build:
                with self.assertRaisesRegex(BinanceArchiveError, "not closed"):
                    with download_binance_archive(key, now=NOW):
                        self.fail("still-open period accepted")
                build.assert_not_called()

    def test_download_witness_is_pinned_read_only_and_closes_transport(self):
        key = BinanceArchiveKey("ETHUSDT", "5m", "monthly", "2025-01")
        blob = package(key, [row(start(key), unit=1000)])
        sidecar = checksum(key, blob)

        class Response(BytesIO):
            headers = {"Content-Encoding": "identity"}

            def __init__(self, url, data):
                super().__init__(data)
                self.url = url

            def geturl(self):
                return self.url

            def getcode(self):
                return 200

        checksum_stream = Response(key.url + ".CHECKSUM", sidecar)
        zip_stream = Response(key.url, blob)
        with mock.patch("history_engine.binance_archive.build_opener") as build:
            open_call = build.return_value.open
            open_call.side_effect = [checksum_stream, zip_stream]
            with download_binance_archive(key, now=NOW, expected_sha256=sha256(blob).hexdigest()) as archive:
                self.assertTrue(checksum_stream.closed and zip_stream.closed)
                self.assertEqual(archive.row_count, 1)
            req = [call.args[0] for call in open_call.call_args_list]
            self.assertEqual([item.get_method() for item in req], ["GET", "GET"])
            self.assertEqual([item.full_url for item in req], [key.url + ".CHECKSUM", key.url])
            self.assertTrue(all(item.get_header("Authorization") is None for item in req))
        with mock.patch("history_engine.binance_archive.build_opener") as build:
            open_call = build.return_value.open
            open_call.return_value = Response(key.url + ".CHECKSUM", sidecar)
            with self.assertRaisesRegex(BinanceArchiveError, "edition"):
                with download_binance_archive(key, now=NOW, expected_sha256="0" * 64):
                    self.fail("wrong pin reached archive fetch")
            self.assertEqual(open_call.call_count, 1)

    def test_compressed_byte_limit_and_cancel_before_archive_issuance(self):
        key = BinanceArchiveKey("BTCUSDT", "5m", "daily", "2024-12-30")
        blob = package(key, [row(start(key))])
        with mock.patch("history_engine.binance_archive.MAX_ARCHIVE_BYTES", len(blob) - 1):
            with self.assertRaisesRegex(BinanceArchiveError, "archive limit"):
                with verify_binance_archive(key, BytesIO(blob), checksum(key, blob), now=NOW):
                    self.fail("oversized archive accepted")
        calls = 0
        def check():
            nonlocal calls
            calls += 1
            if calls == 3:
                raise InterruptedError("caller cancelled")
        with self.assertRaises(InterruptedError):
            with verify_binance_archive(
                key, BytesIO(blob), checksum(key, blob), now=NOW, check_cancelled=check,
            ):
                self.fail("cancelled archive issued")
