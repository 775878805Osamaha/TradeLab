import contextlib
import io
import json
from pathlib import Path
import tempfile
import unittest
from decimal import Decimal
from compare_ohlc_exports import compare, main, read_bars, stamp

A = Decimal
PRICE = tuple(map(A, ("10", "12", "9", "11")))


class OhlcAuditTest(unittest.TestCase):
    def read(self, raw, unit="iso"):
        return read_bars(io.StringIO(raw), unit, "Broker A", "XAUUSD", "3m")

    def test_same_moment_different_zones_and_seconds(self):
        t = stamp("2026-12-08T06:03:00Z", "iso")
        self.assertEqual(t, stamp("2026-12-08T09:03:00+03:00", "iso"))
        self.assertEqual(t, stamp(str(t // 1000), "s"))
        with self.assertRaises(ValueError):
            stamp("2026-12-08T09:03:00", "iso")

    def test_decimal_and_first_ohlc_difference(self):
        actual = {1000: PRICE, 2000: tuple(map(A, ("10", "12", "9", "11.001")))}
        reference = {1000: PRICE, 2000: PRICE}
        exact = compare(actual, reference, 1, 2500, A(0))
        self.assertEqual(exact["first_difference"]["fields"]["close"]["delta"], "0.001")
        self.assertEqual(exact["first_difference"]["utc_ms"], 2000)
        self.assertEqual(compare(actual, reference, 1, 2500, A("0.001"))["status"], "match")

    def test_reports_missing_candles_without_filling(self):
        report = compare({1000: PRICE, 3000: PRICE}, {1000: PRICE, 2000: PRICE},
                         1000, 3000, A(0))
        self.assertEqual(report["first_difference"],
                         {"utc_ms": 2000, "kind": "missing_in_actual"})
        self.assertEqual(report["mismatch_count"], 2)
        self.assertEqual(compare({}, {}, 1000, 2000, A(0))["status"], "no_overlap")

    def test_continuous_gold_window_detects_candle_both_exports_omit(self):
        fixture = Path(__file__).resolve().parents[1] / (
            "flutter_app/test/fixtures/xauusd_fxcm_tradingview_3m_reference.json")
        rows = json.loads(fixture.read_text())["referenceBars"]
        original = {stamp(row["utc"], "iso"): tuple(
            A(row[key]) for key in ("open", "high", "low", "close")) for row in rows}
        start, middle, end = original
        strict = {"continuous_step_ms": 180_000}
        full = compare(original, original, start, end, A(0), **strict)
        self.assertEqual((full["status"], full["expected_count"], full["match_count"]),
                         ("match", 3, 3))
        shortened = {key: original[key] for key in (start, end)}
        self.assertEqual(compare(shortened, shortened, start, end, A(0))["status"], "match")
        report = compare(shortened, shortened, start, end, A(0), **strict)
        self.assertEqual(report["first_difference"], {"utc_ms": middle, "kind": "missing_in_both"})
        self.assertEqual(report["missing_in_both_count"], 1)
        self.assertEqual(report["match_count"], 2)
        self.assertEqual(report["status"], "different")
        with self.assertRaisesRegex(ValueError, "off-grid"):
            compare({start + 60_000: PRICE}, original, start, end, A(0), **strict)
        with self.assertRaisesRegex(ValueError, "aligned"):
            compare(original, original, start, end - 60_000, A(0), **strict)

    def test_cli_continuous_reports_missing_final_candle(self):
        with tempfile.TemporaryDirectory() as tmp:
            a = Path(tmp) / "export.csv"
            a.write_text("UTC,Open,High,Low,Close\n2026-12-08T13:42:00Z,10,12,9,11\n")
            with contextlib.redirect_stdout(io.StringIO()) as out:
                result = main(["--actual", str(a), "--reference", str(a),
                               "--actual-feed", "Broker A", "--reference-feed", "Broker A",
                               "--actual-unit", "iso", "--reference-unit", "iso",
                               "--actual-quote", "bid", "--reference-quote", "bid",
                               "--symbol", "XAUUSD", "--interval", "3m",
                               "--from-utc", "2026-12-08T13:42:00Z",
                               "--to-utc", "2026-12-08T13:45:00Z",
                               "--require-contiguous"])
            report = json.loads(out.getvalue())
            self.assertEqual(result, 1)
            self.assertEqual(report["first_difference"]["kind"], "missing_in_both")
            self.assertEqual(report["expected_count"], 2)

    def test_duplicate_invalid_or_synthetic_candle_fails(self):
        header = "symbol,interval,price kind,time,open,high,low,close\n"
        row = "XAUUSD,3m,OHLC,1000,10,12,9,11\n"
        for value in (header + row * 2, header + row.replace("OHLC", "Heikin-Ashi"),
                      header + row.replace(",12,", ",8,"), header + row.replace("3m", "5m")):
            with self.assertRaises(ValueError):
                self.read(value, "ms")

    def test_cli_rejects_different_brokers_before_loading_files(self):
        with contextlib.redirect_stderr(io.StringIO()) as err:
            result = main(["--actual", "not-opened.csv", "--reference", "not-opened.csv",
                           "--actual-feed", "Broker A", "--reference-feed", "Broker B",
                           "--actual-unit", "iso", "--reference-unit", "s",
                           "--actual-quote", "bid", "--reference-quote", "bid",
                           "--symbol", "XAUUSD", "--interval", "3m",
                           "--from-utc", "2026-12-08T06:00:00Z",
                           "--to-utc", "2026-12-08T06:03:00Z"])
        self.assertEqual(result, 2)
        self.assertIn("declared broker feed", err.getvalue())

    def test_cli_matches_cross_format_export(self):
        with tempfile.TemporaryDirectory() as tmp:
            a, r = Path(tmp) / "trade.csv", Path(tmp) / "ref.csv"
            t = stamp("2026-12-08T06:00:00Z", "iso")
            a.write_text("Symbol,Interval,Price kind,UTC,Open,High,Low,Close\n"
                         "XAUUSD,3m,OHLC,2026-12-08T09:00:00+03:00,10,12,9,11\n")
            r.write_text(f"time,open,high,low,close\n{t // 1000},10.0,12.0,9.0,11.0\n")
            with contextlib.redirect_stdout(io.StringIO()) as out:
                result = main(["--actual", str(a), "--reference", str(r),
                               "--actual-feed", "Broker A", "--reference-feed", "Broker A",
                               "--actual-unit", "iso", "--reference-unit", "s",
                               "--actual-quote", "bid", "--reference-quote", "bid",
                               "--symbol", "XAUUSD", "--interval", "3m",
                               "--from-utc", "2026-12-08T06:00:00Z",
                               "--to-utc", "2026-12-08T06:03:00Z"])
            self.assertEqual(result, 0, out.getvalue())
            self.assertIn('"match_count": 1', out.getvalue())


if __name__ == "__main__":
    unittest.main()
