from hashlib import sha256
import json
from math import log
import unittest
from unittest.mock import patch

from experiment_identity import load_verified_record
from local_worker import LocalLab
from role_market_scout import read_profile
from role_runtime import run
from test_intent_backtest import IntentBacktestTest
from pipeline import canonical


class MarketScoutTest(unittest.TestCase):
    def setUp(self):
        self.h = IntentBacktestTest()
        self.h.setUp()
        self.addCleanup(self.h.doCleanups)
        self.identifier, _ = self.h.freeze()

    def test_qualified_engine_input_report_and_cli_reopen(self):
        self.assertIsNone(read_profile(self.h.lab, self.identifier))
        self.assertEqual(run(self.h.lab, self.identifier)["state"], "complete")
        _, data = load_verified_record(self.h.lab, self.identifier)
        wire = read_profile(self.h.lab, self.identifier)
        value = json.loads(wire["body"])
        self.assertEqual(wire["sha256"], sha256(wire["body"].encode()).hexdigest())
        self.assertEqual(value["closed_bars"], 256)
        self.assertEqual(value["open"], data.bars[-256].time.isoformat())
        self.assertEqual(value["close_exclusive"], data.bars[-1].close_time.isoformat())
        self.assertEqual(value["data_sha256"], data.receipt["sha256"])
        self.assertEqual(value["return_observations"], 255)
        self.assertAlmostEqual(value["metrics"]["mean_log_return_bps"],
                               log(data.bars[-1].close / data.bars[-256].close) * 10_000 / 255)
        last = data.bars[-21:]
        self.assertAlmostEqual(value["metrics"]["relative_volume_previous_20"],
                               last[-1].volume * 20 / sum(b.volume for b in last[:-1]))
        tr = lambda a, b: max(b.high, a.close) - min(b.low, a.close)
        self.assertAlmostEqual(value["metrics"]["atr14_simple_price_units"],
                               sum(tr(a, b) for a, b in zip(last[-15:], last[-14:])) / 14)
        self.assertFalse(value["order_flow_available"] or value["qualification"] or value["paper_eligible"])
        self.assertEqual(self.h.invoke("read-market-profile", self.identifier).stdout,
                         canonical(wire) + "\n")
        with patch("role_market_scout.profile", side_effect=AssertionError("reran")):
            self.assertEqual(read_profile(LocalLab(self.h.root), self.identifier), wire)

    def test_report_rejects_cross_intent_pointer(self):
        with patch("intent_backtest.execute", side_effect=ValueError("test stop after scouting")):
            with self.assertRaisesRegex(ValueError, "after scouting"):
                run(self.h.lab, self.identifier)
        wire = read_profile(self.h.lab, self.identifier)
        body = json.loads(wire["body"])
        body["experiment_sha256"] = "0" * 64
        with self.h.lab.queue._transaction() as db:
            digest, = db.execute("SELECT digest FROM local_role_steps_v1 WHERE phase=1").fetchone()
            witness = json.loads(self.h.lab.get(digest))
            witness["market_profile_sha256"] = self.h.lab.put(canonical(body).encode())
            new = self.h.lab.put(canonical(witness).encode())
            db.execute("UPDATE local_role_steps_v1 SET digest=? WHERE phase=1", (new,))
        with self.assertRaisesRegex(ValueError, "scout checkpoint"):
            read_profile(self.h.lab, self.identifier)
