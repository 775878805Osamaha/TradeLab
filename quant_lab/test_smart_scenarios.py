from dataclasses import replace
from datetime import datetime, timedelta, timezone
from math import sin
import unittest
from unittest.mock import patch

from market_data import Dataset, MarketBar
from smart_scenarios import plan, relative_volume, scan
from scenario_study import resolve, score


def fixture(n, interval=3):
    start = datetime(2025, 12, 1, tzinfo=timezone.utc)
    step = timedelta(minutes=interval)
    bars = []
    for i in range(n):
        x = 100 + 4 * sin(i * 0.34) + i * 0.02
        bars.append(
            MarketBar(start + i * step, x, x + 1, x - 1, x + 0.5, 100 + i, start + (i + 1) * step)
        )
    return Dataset(
        tuple(bars),
        dict(
            provider="binance",
            symbol="BTCUSDT",
            price_basis="last_trade",
            timeframe=f"{interval}m",
            provenance="fixture",
        ),
    )


class ScenarioTests(unittest.TestCase):
    def setUp(self):
        self.d = fixture(180)
        self.h = fixture(36, 15)
        self.a = self.d.bars
        self.cutoff = self.a[-1].close_time

    def test_future_mutation_and_append(self):
        earlier = self.a[151].close_time
        old = scan(self.d, self.h, as_of=earlier)
        self.assertEqual(old, scan(self.d, self.h, as_of=self.cutoff)[:152])
        altered = replace(
            self.h, bars=self.h.bars[:30] + tuple(replace(b, high=99999) for b in self.h.bars[30:])
        )
        self.assertEqual(old, scan(self.d, altered, as_of=self.cutoff)[:152])
        self.assertEqual(old, scan(replace(self.d, bars=self.a[:152]), self.h, as_of=earlier))
        for i, row in enumerate(old):
            if row and row["chan"]["fractal"]:
                self.assertLessEqual(row["chan"]["fractal"]["confirmedAt"], i)

    def test_gap_duplicate_invalid(self):
        for bars in (
            self.a[:42] + self.a[43:],
            self.a[:42] + self.a[41:],
            self.a[:-1] + (replace(self.a[-1], low=float("nan")),),
        ):
            with self.assertRaises(ValueError):
                scan(replace(self.d, bars=bars), self.h, as_of=self.cutoff)

    def test_identity(self):
        with self.assertRaises(ValueError):
            scan(
                self.d,
                replace(self.h, receipt=dict(self.h.receipt, symbol="ETHUSDT")),
                as_of=self.cutoff,
            )

    def test_stale_higher(self):
        r = scan(self.d, replace(self.h, bars=self.h.bars[:-2]), as_of=self.cutoff)[-1]
        self.assertEqual((r["higher_status"], r["agreement"]), ("stale", "insufficient"))

    def test_volume(self):
        self.assertIsNone(
            relative_volume([replace(self.a[0], volume=0)] + list(self.a[1:20]), self.a[20])
        )
        self.assertAlmostEqual(relative_volume(self.a[:20], self.a[20]), 120 / 109.5)
        with self.assertRaises(ValueError):
            relative_volume(self.a[:21], self.a[20])

    def test_same_slot(self):
        daily = fixture(7, 1440).bars
        self.assertAlmostEqual(
            relative_volume(daily[:-1], daily[-1], lambda b: (b.time.date(), 600, 3)), 106 / 102.5
        )

    def test_activation_and_ambiguity(self):
        p = plan("long", 100, 1, 97)
        go = replace(self.a[0], close=100.5, high=110, low=90)
        self.assertEqual(resolve(p, [go]), "pending")
        self.assertEqual(resolve(p, [go, go]), "ambiguous")
        self.assertEqual(resolve(p, [replace(go, close=96)]), "invalid")
        self.assertEqual(resolve(p, [go, replace(go, low=100)]), "target2")
        self.assertEqual(
            resolve(plan("short", 100, 1, 103), [replace(go, close=99.5), replace(go, high=100)]),
            "target2",
        )

    def test_center_anchor_and_flow(self):
        # Inject a known, previously confirmed center to force a boundary event.
        b = replace(self.a[-2], high=151, close=150)
        data = replace(self.d, bars=self.a[:-2] + (b, self.a[-1]))
        fake = [{"center": (80, 120)} for _ in self.a]
        with patch("smart_scenarios.structure", return_value=fake):
            r = scan(data, self.h, as_of=self.cutoff, minutes=fixture(540, 1), buys=[60] * 540)
            self.assertEqual(r[-2]["anchor_kind"], "center")
            self.assertAlmostEqual(r[-2]["avwap"], (151 + b.low + 150) / 3)
            self.assertEqual([x["flow_minutes"] for x in r[-2:]], [3, 5])
            self.assertAlmostEqual(r[-2]["buy_share"], 180 / sum(range(634, 637)))

    def test_nonoverlap_next_open(self):
        out = score(self.a, [(0, 1), (2, 1), (12, -1), (179, 1)], 12, 10)
        self.assertEqual((out["n"], out["pending"]), (2, 1))
        one = score(self.a, [(0, 1)], 3, 10)
        self.assertAlmostEqual(
            one["mean_net_bps"], (self.a[3].close / self.a[1].open - 1) * 10000 - 10, 3
        )

    def test_paired_outcome(self):
        from scenario_study import paired_exits

        rows = scan(self.d, self.h, as_of=self.cutoff)
        fills = [
            (50, "entry", "sell", "100", "1"),
            (52, "exit_stop", "buy", "101", "1"),
            (60, "entry", "buy", "102", "1"),
        ]
        result = paired_exits(rows, self.a, fills, 10)
        self.assertEqual(result["open_excluded"], 1)
        self.assertEqual(result["subsets"]["original"]["mean_net_bps"], -110)
        with self.assertRaises(ValueError):
            paired_exits(rows, self.a, fills[1:], 10)

    def test_archive_rejects_unverified(self):
        from scenario_history import read_days
        from pathlib import Path
        from tempfile import TemporaryDirectory

        with TemporaryDirectory() as tmp:
            p = Path(tmp) / "BTCUSDT-3m-2025-12-01.zip"
            p.write_bytes(b"corrupted")
            Path(str(p) + ".CHECKSUM").write_text("0" * 64)
            with self.assertRaisesRegex(ValueError, "checksum"):
                read_days(tmp, "BTCUSDT", 3, ["2025-12-01"])
