"""Ensure the mobile projection cannot promote unsupported research metrics."""
from copy import deepcopy
from hashlib import sha256
import os
from pathlib import Path
from tempfile import TemporaryDirectory
import zipfile
import unittest

from desk_research_analytics import project
from desk_agent_journey import read, run
from local_worker import LocalLab
from pipeline import canonical
import test_desk_agent_ablation as fixture_module
from test_intent_backtest import STRATEGY


class DeskResearchAnalyticsTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        super().setUpClass()
        fixture = fixture_module.DeskAgentAblationTest()
        cls.addClassCleanup(fixture.doCleanups)
        fixture.setUp()
        cls.lab = fixture.lab
        rev = cls.lab.strategy_registry().freeze(
            "native-desk-analytics-test", STRATEGY, {}, author="owner", engine_version="fixture"
        )["revision_sha256"]
        data = cls.lab.enqueue_development("analytics-test-input", fixture.raw, fixture.manifest, 500)
        cls.intent = cls.lab.record_development_intent(rev, data)["experiment_sha256"]
        cls.report = run(cls.lab, cls.intent)

    def test_projection_from_reopened_real_pine_fixture(self):
        session = self.report["session"]["session_sha256"]
        reopened = read(LocalLab(self.lab.root), session)
        first = project(self.report)
        self.assertEqual(first, project(reopened))
        self.assertEqual(first["status"], "available")
        self.assertEqual(first["engine_status"], {"pine": "executed", "quantstats": "not_run",
            "vectorbt": "not_run", "freqtrade": "not_run"})
        self.assertEqual([arm["arm"] for arm in first["forward"]], ["zero", "single", "multi"])
        self.assertEqual({arm["bars"] for arm in first["forward"]}, {155})
        self.assertEqual(first["conditions"]["commission_pct_per_fill"], "0.1")
        self.assertIn("profit_factor", first["unavailable"])
        self.assertNotIn("profit_factor", first["forward"][0])
        self.assertFalse(first["authoritative_execution"])

    def test_projection_waits_and_distinguishes_not_run(self):
        prior = {**self.report, "comparison": None, "state": "comparison_pending"}
        result = project(prior)
        self.assertEqual(result["engine_status"]["pine"], "pending")
        self.assertEqual(result["forward"], [])
        with self.assertRaises(ValueError):
            project({**prior, "state": "complete"})

    def test_project_rejects_authority_or_different_market_tape(self):
        for corrupt in ("execution", "tape", "data", "rows"):
            altered = deepcopy(self.report)
            if corrupt == "execution":
                altered["paper_eligible"] = True
            elif corrupt == "tape":
                altered["comparison"]["forward"]["multi"]["market_tape_sha256"] = "0" * 64
            elif corrupt == "data":
                altered["comparison"]["development_data_sha256"] = "0" * 64
            else:
                altered["comparison"]["forward"]["single"]["bars"] = 3
            with self.subTest(corrupt=corrupt), self.assertRaises(ValueError):
                project(altered)

    def test_none_research_window_means_training_policy_abstained(self):
        altered = deepcopy(self.report)
        altered["comparison"]["forward"]["multi"]["window"] = None
        self.assertIsNone(project(altered)["forward"][-1]["window"])




class PublicArchiveDeskAnalyticsTest(unittest.TestCase):
    @unittest.skipUnless(os.getenv("TRADELAB_04C_PUBLIC_ARCHIVE"),
                         "optional official January 2025 BTCUSDT hourly archive")
    def test_official_binance_archive_reopens_immutable_forward_comparison(self):
        path = Path(os.environ["TRADELAB_04C_PUBLIC_ARCHIVE"])
        pin = "e7f2aaa5396a8062a57ab29ce9fab2d76b2c84ec58815d4ab7b3fe16f78c7118"
        self.assertEqual(sha256(path.read_bytes()).hexdigest(), pin)
        with zipfile.ZipFile(path) as archive:
            raw = archive.read("BTCUSDT-1h-2025-01.csv")
        self.assertEqual(len(raw.splitlines()), 744)
        source = ("https://data.binance.vision/data/spot/monthly/klines/"
                  "BTCUSDT/1h/BTCUSDT-1h-2025-01.zip")
        with TemporaryDirectory() as tmp:
            root = Path(tmp)
            csv, manifest = root / "asset.csv", root / "manifest.json"
            csv.write_bytes(raw)
            manifest.write_text(canonical({
                "provider": "binance", "symbol": "BTCUSDT", "timeframe": "1h",
                "format": "binance_klines_csv", "timestamp_unit": "us",
                "tick_size": "0.01", "source_uri": source,
                "extracted_at": "2025-02-02T00:00:00+00:00",
                "sha256": sha256(raw).hexdigest(),
            }))
            lab = LocalLab(root / "research")
            # The public archive is a development tape. No other range is fetched.
            job = lab.enqueue_development("public-btc-hourly-202501", csv, manifest, 930)
            revision = lab.strategy_registry().freeze(
                "public-hourly-pine", STRATEGY, {}, author="owner", engine_version="public-witness"
            )
            intent = lab.record_development_intent(revision["revision_sha256"], job)["experiment_sha256"]
            journey = run(lab, intent)
            self.assertEqual(journey["state"], "complete")
            self.assertEqual(journey, read(LocalLab(lab.root),
                                          journey["session"]["session_sha256"]))
            result = project(journey)
            self.assertEqual(result["train_range"], [0, 446])
            self.assertEqual(result["embargo_range"], [446, 451])
            self.assertEqual(result["forward_range"], [451, 744])
            self.assertEqual(result["forward_start_ms"], 1737313200000)
            self.assertEqual(result["forward_end_ms"], 1738368000000)
            self.assertEqual(result["market_tape_sha256"],
                             "883bff647da7cfa1e138092ad7d76dac294558ea794c5984cee3cfcf87f1bcca")
            self.assertEqual([arm["fills"] for arm in result["forward"]], [42, 42, 0])
            self.assertEqual([arm["window"] for arm in result["forward"]], [16, 32, None])
            self.assertFalse(result["authoritative_execution"])
