from datetime import datetime, timedelta, timezone
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

from archive_window_audit import audit_windows
from test_long_binance_research import archive


def month_fixture(root, month, *, missing_last=False):
    start = datetime.fromisoformat(month + "-01T00:00:00+00:00")
    after = (start.replace(day=28) + timedelta(days=4)).replace(day=1)
    size = int((after - start).total_seconds()) // 14400
    unit = 1000 if start.year < 2025 else 1000000
    begin = int(start.timestamp()) * unit
    raw = "".join(
        f"{t},100,102,99,101,20,{t+14400*unit-1},0,1,10,0,0\n"
        for t in (begin + k * 14400 * unit for k in range(size - int(missing_last)))
    )
    archive(root, "BTCUSDT-4h-" + month, raw.encode())


class ArchiveWindowAuditTest(unittest.TestCase):
    def test_mixed_units_share_a_window_and_rejection_starts_new_window(self):
        with TemporaryDirectory() as tmp:
            root = Path(tmp)
            for month in ("2024-12", "2025-01", "2025-02", "2025-04"):
                month_fixture(root, month, missing_last=month == "2025-02")
            result = audit_windows(root, "BTCUSDT", "4h",
                ("2024-12", "2025-01", "2025-02", "2025-03", "2025-04"),
                datetime.now(timezone.utc).isoformat())
            self.assertEqual(result["longest_clean_window"],
                {"first_month": "2024-12", "last_month": "2025-01", "months": 2, "bars": 372})
            self.assertEqual([w["months"] for w in result["clean_windows"]], [2, 1])
            self.assertEqual([r["month"] for r in result["rejected"]], ["2025-02", "2025-03"])
            self.assertIn("verified_zip_sha256", result["rejected"][0])
            self.assertIn("incomplete", result["rejected"][0]["reason"])
            self.assertIn("unknown", result["rejected"][1]["reason"])

    def test_noncontiguous_request_rejected(self):
        with self.assertRaisesRegex(ValueError, "consecutive"):
            audit_windows(Path("."), "BTCUSDT", "1h", ("2024-12", "2025-02"), "unused")


if __name__ == "__main__":
    unittest.main()
