import csv
from io import StringIO
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest import TestCase

from .export_preview34_indicator_candidate import DAY_MS, SYMBOLS, build_candidate


class Preview34IndicatorCandidateTests(TestCase):
    def _run(self, times, prices, volumes, hints, *, symbol=SYMBOLS[0]):
        with TemporaryDirectory() as tmp:
            path = Path(tmp, "input.csv")
            with path.open("w", newline="") as stream:
                writer = csv.writer(stream)
                writer.writerow(("utc_open_ms", "confirmed", "open", "high", "low",
                                 "close", "volume", "vwap"))
                for t, p, v, h in zip(times, prices, volumes, hints, strict=True):
                    writer.writerow((t, 1, p, p, p, p, v, h))
            output = build_candidate(path, symbol, 60)
        return list(csv.DictReader(StringIO(output)))

    def test_midnight_reset_partial_first_session_and_zero_volume(self):
        hour = DAY_MS // 24
        times = range(22 * hour, 28 * hour, hour)
        rows = self._run(times, [10, 20, 30, 40, 50, 60],
                         [1, 1, 0, 1, 3, 1], [999] * 6)
        self.assertEqual([x["vwap"] for x in rows], ["", "", "", "40.0", "47.5", "50.0"])
        self.assertEqual([float(x["volume_plot"]) for x in rows], [1, 1, 0, 1, 3, 1])
        self.assertEqual(rows[3]["utc_open_ms"], str(DAY_MS + hour))
        self.assertTrue(all(x["confirmed"] == "1" for x in rows))

    def test_reject_gap_and_separate_non_spot_calendars(self):
        with self.assertRaisesRegex(ValueError, "gap"):
            self._run([0, 7_200_000], [1, 2], [1, 1], [0, 0])
        with self.assertRaisesRegex(ValueError, "Spot"):
            self._run([0], [1], [1], [0], symbol="XAUUSD")

    def test_engine_output_does_not_read_reference_plots(self):
        hours = range(0, 150 * 3_600_000, 3_600_000)
        prices = [100 + index % 13 for index in range(150)]
        self.assertEqual(self._run(hours, prices, [2] * 150, [99] * 150),
                         self._run(hours, prices, [2] * 150, [-15] * 150))
        self.assertTrue(self._run(hours, prices, [2] * 150, [99] * 150)[-1]["adx"])
