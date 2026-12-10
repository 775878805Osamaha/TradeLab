import importlib.util
import json
import os
from pathlib import Path
import subprocess
import sys
import unittest
from decimal import Decimal as D

from offline_engine_comparison import synthetic
from offline_vnpy_stage11 import adjust, cases, check_ledger, independent_expected


class Stage11VnpyFixtureTests(unittest.TestCase):
    def test_case_geometry_and_exact_touch(self):
        fixtures, evidence = cases()
        self.assertEqual(len(fixtures), 10)
        self.assertEqual(len({row[0] for row in fixtures}), 10)
        self.assertIsNone(evidence)
        for name, side, kind, bars, slip in fixtures:
            self.assertEqual(len(bars), 8, name)
            if kind == "limit":
                self.assertEqual(bars[2].low if side == "long" else bars[2].high,
                                 D(98) if side == "long" else D(102))
            else:
                self.assertIn(bars[0].volume, (D(".25"), D(100)))
                self.assertIn(slip, (D(0), D(".5")))

    def test_independent_pnl_and_bad_ledger(self):
        expected = independent_expected(synthetic("short"), "short", "gap", D(".5"))
        self.assertEqual(expected["totals"]["net_pnl"], D("-28.025"))
        self.assertEqual(expected["trades"][1]["price"], D(110))
        with self.assertRaises(AssertionError):
            check_ledger({**expected, "totals": expected["totals"] | {"commission": D(0)}}, expected)
        with self.assertRaisesRegex(ValueError, "both"):
            cases(checksum="unpaired")
        touch = independent_expected(adjust(synthetic("long"), False), "long", "limit", D(0))
        self.assertEqual(touch["trades"][0]["price"], D(98))


@unittest.skipUnless(os.getenv("TRADELAB_VNPY_OFFLINE") == "1", "isolated vn.py wheels required")
class Stage11VnpyIsolatedIntegrationTests(unittest.TestCase):
    def test_native_bars_fills_and_cost_accounting(self):
        self.assertIsNotNone(importlib.util.find_spec("vnpy_ctastrategy"))
        env = dict(os.environ)
        env.pop("TRADELAB_VNPY_OFFLINE", None)
        for k in tuple(env):
            if k.lower().endswith("_proxy") or k.lower().endswith("_api_key"):
                env.pop(k)
        archive = env.get("TRADELAB_VNPY_BTC_ARCHIVE")
        checksum = env.get("TRADELAB_VNPY_BTC_CHECKSUM")
        self.assertEqual(bool(archive), bool(checksum))
        cmd = [sys.executable, str(Path(__file__).with_name("offline_vnpy_stage11.py"))]
        if archive:
            cmd.extend(["--archive", archive, "--checksum", checksum])
        result = json.loads(subprocess.check_output(cmd, text=True, env=env, timeout=40))
        self.assertIn("verified EPERM", result["network_boundary"])
        self.assertFalse(result["gateway_connected"])
        self.assertEqual(result["fixture_count"], 12 if archive else 10)
        r = {case["case"]: case for case in result["results"]}
        self.assertEqual(len(r), result["fixture_count"])
        for side, positive_fill_offset in (("long", D(".5")), ("short", D("-.5"))):
            for cost in ("0", "0.5"):
                min_vol = r[f"{side}_gap_slip_{cost}_volume_0.25"]
                max_vol = r[f"{side}_gap_slip_{cost}_volume_100"]
                self.assertEqual(min_vol["ledger"], max_vol["ledger"])
                self.assertEqual([D(t["quantity"]) for t in min_vol["ledger"]["trades"]], [D("2.5")] * 2)
                x = min_vol["comparison_pine"]["diff_pine_minus_vnpy"]
                expected = positive_fill_offset if cost != "0" else D(0)
                self.assertEqual(D(x["entry_px"]), expected)
                self.assertEqual(D(x["exit_px"]), -expected)
                self.assertEqual(D(x["net"]), D(0))
            self.assertIn("unsupported Pine limit", r[f"{side}_exact_touch"]["comparison_pine"]["status"])
            if archive:
                x = r[f"public_binance_{side}_next_open"]["comparison_pine"]["diff_pine_minus_vnpy"]
                self.assertTrue(all(abs(D(str(v))) <= D("1e-7") for v in x.values()))


if __name__ == "__main__":
    unittest.main()
