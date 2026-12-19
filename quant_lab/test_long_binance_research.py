from datetime import datetime, timedelta, timezone
from hashlib import sha256
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
from zipfile import ZipFile

from long_binance_research import read_checked_zip, run_market


def archive(folder, stem, raw, member=None):
    path = folder / (stem + ".zip")
    with ZipFile(path, "w") as z:
        z.writestr(member or stem + ".csv", raw)
    check = folder / (path.name + ".CHECKSUM")
    check.write_text(sha256(path.read_bytes()).hexdigest() + "  " + path.name + "\n")
    return path


class LongResearchTest(unittest.TestCase):
    def test_archive_checksum_and_member_both_verified(self):
        with tempfile.TemporaryDirectory() as d:
            folder = Path(d)
            path = archive(folder, "fixture", b"part\n")
            self.assertEqual(read_checked_zip(folder, "fixture")[0], b"part\n")
            path.write_bytes(path.read_bytes() + b"changed")
            with self.assertRaisesRegex(ValueError, "SHA-256 mismatch"):
                read_checked_zip(folder, "fixture")
            archive(folder, "fixture", b"part\n", member="../unsafe.csv")
            with self.assertRaisesRegex(ValueError, "unexpected member"):
                read_checked_zip(folder, "fixture")

    def test_pipeline_receives_only_exact_development_bytes(self):
        with tempfile.TemporaryDirectory() as d:
            folder = Path(d)
            out = folder / "outputs"
            out.mkdir()
            start = datetime(2025, 1, 1, tzinfo=timezone.utc)
            day_end = datetime(2025, 2, 1, tzinfo=timezone.utc)
            row = []
            while start < day_end:
                t = int(start.timestamp()) * 1_000_000
                row.append(f"{t},100,102,99,101,20,{t+3599999999},0,1,10,0,0\n".encode())
                start += timedelta(hours=1)
            raw = b"".join(row)
            archive(folder, "BTCUSDT-1h-2025-01", raw)
            with patch("long_binance_research.MONTHS", ("2025-01",)), \
                 patch("long_binance_research.development", return_value={}) as research, \
                 patch("long_binance_research.arabic_report", return_value=""):
                result = run_market(folder, out, "BTCUSDT", "1h", "2026-12-09T16:59:00+00:00")
            args = research.call_args.args
            self.assertEqual((len(args[0].bars), args[1]), (595, 744))
            self.assertEqual(result["public_remainder_excluded"], 149)
            self.assertFalse(result["private_holdout_used"])
            self.assertEqual(args[0].receipt["sha256"], sha256(b"".join(row[:595])).hexdigest())


    def test_ms_to_us_transition_preserves_ohlcv_and_exact_boundaries(self):
        with tempfile.TemporaryDirectory() as d:
            folder = Path(d)
            out = folder / "outputs"
            out.mkdir()
            for month, unit in (("2024-12", 1000), ("2025-01", 1_000_000)):
                start = datetime.fromisoformat(month+"-01T00:00:00+00:00")
                rows = []
                for i in range(31 * 6):
                    t = int((start + timedelta(hours=4 * i)).timestamp()) * unit
                    rows.append(f"{t},100,102,99,101,20,{t+14400*unit-1},0,1,10,0,0\n")
                archive(folder, f"BTCUSDT-4h-{month}", "".join(rows).encode())
            with patch("long_binance_research.development", return_value={}) as research, \
                 patch("long_binance_research.arabic_report", return_value=""):
                result = run_market(folder, out, "BTCUSDT", "4h", "2026-12-09T16:59:00+00:00",
                                    months=("2024-12", "2025-01"))
            inp, total = research.call_args.args
            self.assertEqual((len(inp.bars), total), (297, 372))
            self.assertEqual(inp.bars[185].close_time, inp.bars[186].time)
            self.assertEqual(inp.bars[185].close, inp.bars[186].close)
            self.assertEqual([a["receipt"]["scope"]["timestamp_unit"] for a in result["archives"]],
                             ["ms", "us"])

    def test_rejects_nonconsecutive_or_short_archives_before_research(self):
        with tempfile.TemporaryDirectory() as d:
            folder = Path(d)
            with self.assertRaisesRegex(ValueError, "months must be consecutive"):
                run_market(folder, folder, "BTCUSDT", "1h", "2026-12-09T16:59:00+00:00",
                           months=("2024-12", "2025-02"))
            start = int(datetime(2025, 1, 1, tzinfo=timezone.utc).timestamp()) * 1_000_000
            raw = (f"{start},100,102,99,101,20,{start+3599999999},0,1,10,0,0\n").encode()
            archive(folder, "BTCUSDT-1h-2025-01", raw)
            with self.assertRaisesRegex(ValueError, "incomplete or"):
                run_market(folder, folder, "BTCUSDT", "1h", "2026-12-09T16:59:00+00:00",
                           months=("2025-01",))


if __name__ == "__main__":
    unittest.main()
