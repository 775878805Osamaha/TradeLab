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

    def test_selected_months_keep_calendar_bounds_without_archive_clipping(self):
        windows = plan_horizons(
            archive_first_utc=utc(2024, 2, 1), archive_end_utc=utc(2024, 5, 31),
            timeframe_ms=60_000, horizons=("1m", "3m", "6m"),
        )
        self.assertEqual([p.start_utc for p in windows],
                         [utc(2024, 4, 30), utc(2024, 2, 29), utc(2023, 11, 30)])
        self.assertEqual([p.grid_bars for p in windows], [44640, 132480, 263520])
        self.assertEqual([p.rows_in_archive_envelope for p in windows], [44640, 132480, 172800])
        self.assertEqual([p.exceeds_active_bar_limit for p in windows], [False, True, True])
        self.assertTrue(all(not p.long_run_enabled and not p.android_time_qualified for p in windows))

    def test_custom_window_preflight_matches_authenticated_backtest_and_keeps_unknowns(self):
        from pathlib import Path
        from tempfile import TemporaryDirectory
        from history_engine.preview import PreviewHistory
        from history_engine.schema import SeriesKey
        from history_engine.sealed import seal_rows

        step = 60_000
        series = SeriesKey("binance", "BTCUSDT", step)
        with TemporaryDirectory() as directory:
            path = Path(directory) / "history.tlh"
            secret = b"s" * 32
            archive = seal_rows(path, secret=secret, series=series,
                                rows=((i*step, (i+1)*step, "10", "11", "9", "10", "1")
                                      for i in range(620)), source_receipt_sha256="b" * 64)
            provision = PreviewHistory.from_sealed(
                path, secret=secret, series=series, manifest_sha256=archive.manifest_sha256,
                closed_at_ms=620*step, symbol_mintick="0.01",
            )
            identity = {"provider": "binance", "symbol": "BTCUSDT", "venue": "spot",
                        "timeframe_ms": step}
            cov = provision.execute("deep_backtest_coverage", {"scope": identity})["coverage"]
            epoch = utc(1970)
            to_dt = lambda ms: epoch + timedelta(milliseconds=ms)
            start, end = 15*step, 610*step
            args = dict(archive_first_utc=to_dt(cov["first_open_ms"]),
                        archive_end_utc=to_dt(cov["end_ms"]), timeframe_ms=step,
                        selected_end_utc=to_dt(end), horizons=("custom",),
                        custom_start_utc=to_dt(start))
            unknown, = plan_horizons(**args)
            reviewed, = plan_horizons(**args, reviewed_spans=((epoch, to_dt(620*step)),))
            actual = provision.execute("deep_backtest_run", {
                "scope": identity | {"start_ms": start, "end_ms": end}, "inputs": {},
                "source": '//@version=6\nstrategy("Window witness")\nplot(close)\n',
            })["receipt"]
            self.assertIsNone(unknown.reviewed_rows)
            self.assertEqual((actual["processed"], reviewed.grid_bars, reviewed.reviewed_rows),
                             (595, 595, 595))
            self.assertEqual((actual["start_ms"], actual["end_ms"]), (start, end))
            self.assertFalse(reviewed.long_run_enabled)
            for change in ({"horizons": ("custom", "custom")},
                           {"horizons": (True,)}, {"horizons": ("all",)},
                           {"custom_start_utc": to_dt(start + 1)},
                           {"custom_start_utc": to_dt(end)}):
                with self.subTest(change=change), self.assertRaises(ValueError):
                    plan_horizons(**(args | change))

    def test_preview_preflight_resolves_authenticated_window_before_dispatch(self):
        from pathlib import Path
        from tempfile import TemporaryDirectory
        from unittest.mock import patch
        from history_engine.preview import PreviewHistory
        from history_engine.schema import SeriesKey
        from history_engine.sealed import SealedHistory, seal_rows
        from runtime_probe.replay_worker import ReplayProtocol

        step = 60_000
        epoch = utc(1970)
        start = (utc(2024, 2, 28) - epoch).days * 86_400_000
        end = start + 620 * step
        series = SeriesKey("binance", "BTCUSDT", step)
        with TemporaryDirectory() as directory:
            path = Path(directory) / "history.tlh"
            secret = b"s" * 32
            archive = seal_rows(path, secret=secret, series=series,
                                rows=((i, i+step, "10", "11", "9", "10", "1")
                                      for i in range(start, end, step)),
                                source_receipt_sha256="b" * 64)
            provision = PreviewHistory.from_sealed(
                path, secret=secret, series=series, manifest_sha256=archive.manifest_sha256,
                closed_at_ms=end, symbol_mintick="0.01",
            )
            scope = dict(provider="binance", venue="spot", symbol="BTCUSDT", timeframe_ms=step)
            worker = ReplayProtocol(history_provider=provision)
            def ask(selection, identity=scope):
                return worker.handle(dict(version=1, generation=0, command="deep_backtest_preflight",
                                          scope=identity, selection=selection))

            with patch.object(SealedHistory, "iter_rows",
                              side_effect=AssertionError("preflight traversed candle rows")):
                month = ask({"horizon": "1m"})
                three = ask({"horizon": "3m"})
                custom = ask({"horizon": "custom", "start_ms": start+10*step, "end_ms": end-step})
                self.assertFalse(ask({"horizon": "custom", "start_ms": start+1})["ok"])
                self.assertFalse(ask({"horizon": "all", "end_ms": end+step})["ok"])
                self.assertFalse(ask({"horizon": "all"}, scope | {"symbol": "ETHUSDT"})["ok"])
            self.assertTrue(month["ok"], month)
            m = month["preflight"]
            self.assertEqual((m["bars"], m["covered_bars"], m["uncovered_bars"]), (44640, 620, 44020))
            self.assertEqual(m["blocked_by"], ["archive_coverage"])
            self.assertTrue(three["ok"], three)
            self.assertEqual(three["preflight"]["blocked_by"], ["bar_budget", "archive_coverage"])
            self.assertTrue(custom["ok"], custom)
            c = custom["preflight"]
            self.assertEqual((c["bars"], c["covered_bars"], c["uncovered_bars"]), (609, 609, 0))
            self.assertEqual(c["blocked_by"], [])
            self.assertEqual(c["archive_sha256"], archive.manifest_sha256)
            self.assertNotIn("receipt", custom)
            reply = worker.handle(dict(version=1, generation=0, command="deep_backtest_run",
                scope=scope | {"start_ms": c["start_ms"], "end_ms": c["end_ms"]},
                source='//@version=6\nstrategy("Window witness")\nplot(close)\n', inputs={}))
            self.assertTrue(reply["ok"], reply)
            self.assertEqual(reply["receipt"]["processed"], c["bars"])
            self.assertEqual((reply["receipt"]["start_ms"], reply["receipt"]["end_ms"]),
                             (start+10*step, end-step))
            self.assertEqual(reply["receipt"]["archive_sha256"], archive.manifest_sha256)
