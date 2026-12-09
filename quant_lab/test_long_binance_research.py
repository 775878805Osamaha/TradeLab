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


if __name__ == "__main__":
    unittest.main()
