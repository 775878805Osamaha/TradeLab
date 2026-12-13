from datetime import datetime, timedelta, timezone
from unittest import TestCase

from history_engine.long_run_plan import plan_horizons


def utc(year, month=1, day=1, hour=0, minute=0):
    return datetime(year, month, day, hour, minute, tzinfo=timezone.utc)


class LongRunPlanTests(TestCase):
    def test_exact_calendar_counts_without_silent_shortening(self):
        one, two, five, ten, all_ = plan_horizons(
            archive_first_utc=utc(2017, 8, 17, 4), archive_end_utc=utc(2026),
            timeframe_ms=60_000,
        )
        self.assertEqual([p.grid_bars for p in (one, two, five, ten, all_)],
                         [525600, 1052640, 2629440, 5260320, 4404720])
        self.assertGreater(ten.grid_bars, ten.rows_in_archive_envelope)
        self.assertEqual(ten.rows_in_archive_envelope, all_.grid_bars)
        self.assertIsNone(ten.reviewed_rows)
        self.assertTrue(all(p.exceeds_active_bar_limit for p in (one, two, five, ten, all_)))
        self.assertEqual((one.nominal_block_count, one.minimum_shards_by_block_count), (4107, 1))
        self.assertEqual((ten.nominal_block_count, ten.minimum_shards_by_block_count), (41097, 6))
        self.assertEqual(one.active_bar_limit, 100000)
        self.assertEqual(one.current_per_sealed_file_bytes, 28 * 1024 * 1024)
        self.assertEqual((one.embedded_default_seconds, one.embedded_max_seconds,
                          one.existing_worker_wall_ceiling_seconds), (15, 45, 120))

    def test_projection_ceilings_and_margin_are_not_qualification(self):
        one, *_ = plan_horizons(archive_first_utc=utc(2017, 8, 17, 4),
                                archive_end_utc=utc(2026), timeframe_ms=60_000)
        self.assertEqual((one.linux_projection_cpu_ms, one.linux_projection_wall_ms),
                         (418389, 420766))
        self.assertEqual((one.proposal_cpu_with_margin_seconds,
                          one.proposal_wall_with_margin_seconds), (523, 526))
        self.assertEqual(one.required_rows_per_second_at_max_transport, 11680)
        self.assertFalse(one.long_run_enabled)
        self.assertFalse(one.android_time_qualified)

    def test_leap_anniversary_and_explicit_five_minute_or_hour(self):
        leap, *_ = plan_horizons(archive_first_utc=utc(2017, 8, 17, 4),
                                 archive_end_utc=utc(2024, 2, 29, 4), timeframe_ms=60_000)
        self.assertEqual(leap.start_utc, utc(2023, 2, 28, 4))
        self.assertEqual(leap.grid_bars, 527040)
        f, *_ = plan_horizons(archive_first_utc=utc(2017, 8, 17, 4),
                              archive_end_utc=utc(2026), timeframe_ms=300_000)
        self.assertEqual(f.grid_bars, 105120)
        self.assertTrue(f.exceeds_active_bar_limit)
        *_, all_ = plan_horizons(archive_first_utc=utc(2017, 8, 17, 4),
                                 archive_end_utc=utc(2026, 12, 13), timeframe_ms=3_600_000)
        self.assertEqual(all_.grid_bars, 81716)
        self.assertFalse(all_.exceeds_active_bar_limit)
        self.assertFalse(all_.long_run_enabled)

    def test_coverage_preserves_exact_gaps_and_unknown(self):
        one, *_ = plan_horizons(
            archive_first_utc=utc(2025), archive_end_utc=utc(2026), timeframe_ms=60_000,
            reviewed_spans=((utc(2025), utc(2025, 2)), (utc(2025, 2, 1, 0, 2), utc(2026))),
        )
        self.assertEqual(one.reviewed_rows, 525598)
        self.assertEqual(one.missing_or_unverified_rows, 2)

    def test_invalid_or_overlapping_coverage_is_not_coerced(self):
        params = dict(archive_first_utc=utc(2020), archive_end_utc=utc(2026),
                      timeframe_ms=60_000)
        for change in (
            {"selected_end_utc": utc(2026) + timedelta(minutes=1)},
            {"selected_end_utc": utc(2026).replace(tzinfo=None)},
            {"selected_end_utc": utc(2026).replace(microsecond=1)},
            {"timeframe_ms": 0},
            {"timeframe_ms": 1_000_001},
            {"reviewed_spans": ((utc(2021), utc(2023)), (utc(2022), utc(2023)))},
            {"reviewed_spans": ((utc(2019), utc(2020)),)},
        ):
            with self.subTest(change=change), self.assertRaises(ValueError):
                plan_horizons(**(params | change))
