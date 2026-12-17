from hashlib import sha256
import json
from pathlib import Path
from unittest import TestCase
from unittest.mock import patch

import test_intent_backtest as fixtures
from intent_backtest import execute
from prospective_plan import evaluate, freeze, read


class ProspectiveTest(TestCase):
    start = 1735948800000
    period = 60000
    end = start + 60 * period

    def setUp(self):
        h = fixtures.IntentBacktestTest()
        h.setUp()
        self.addCleanup(h.doCleanups)
        self.lab = h.lab
        self.identifier, _ = h.freeze()
        execute(self.lab, self.identifier)
        self.directory = Path(h.temp)
        with patch("prospective_plan._now", return_value=self.start-1):
            self.plan = freeze(self.lab, self.identifier, self.start, self.end)
            with self.assertRaisesRegex(ValueError, "immutable"):
                freeze(self.lab, self.identifier, self.start, self.end + self.period)

    def artifact(self, start, close=11):
        csv = self.directory / "public.csv"
        raw = "".join(f"{t},10,12,9,{close},1,{t+59999},11,2,1,10,0\n"
                      for t in range(start, start + 60 * self.period, self.period)).encode()
        csv.write_bytes(raw)
        manifest = self.directory / "public.json"
        manifest.write_text(json.dumps({"provider": "binance", "symbol": "BTCUSDT",
            "timeframe": "1m", "format": "binance_klines_csv", "timestamp_unit": "ms",
            "source_uri": "https://api.binance.com/api/v3/klines",
            "extracted_at": "2025-02-01T00:00:00Z", "sha256": sha256(raw).hexdigest()}))
        return csv, manifest

    def test_future_barriers_and_original_engine(self):
        csv, manifest = self.artifact(self.start)
        with patch("prospective_plan._now", return_value=self.end - 1):
            with self.assertRaisesRegex(ValueError, "elapsed"):
                evaluate(self.lab, self.identifier, csv, manifest)
        with patch("prospective_plan._now", return_value=self.end):
            bad = self.artifact(self.start + self.period)
            with self.assertRaisesRegex(ValueError, "exact frozen window"):
                evaluate(self.lab, self.identifier, *bad)
            result = evaluate(self.lab, self.identifier, *self.artifact(self.start))
            body = json.loads(result["body"])
            self.assertEqual((body["plan"], body["bars"], body["fills"], body["closed_trades"]),
                             (self.plan["sha256"], 60, 2, 1))
            self.assertFalse(any(body[key] for key in ("qualification", "independent_holdout",
                                                       "paper_eligible", "clock_authenticated")))
            with patch("prospective_plan.run_backtest", side_effect=AssertionError("rerun")):
                self.assertEqual(evaluate(self.lab, self.identifier, *self.artifact(self.start)), result)
            with self.assertRaisesRegex(ValueError, "different dataset"):
                evaluate(self.lab, self.identifier, *self.artifact(self.start, close=10))

    def test_rehashed_substituted_result_is_not_admitted_on_reopen(self):
        with patch("prospective_plan._now", return_value=self.end):
            result = evaluate(self.lab, self.identifier, *self.artifact(self.start))
        self.assertEqual(read(self.lab, self.identifier), result)
        changed = json.loads(result["body"])
        changed["qualification"] = True
        pin = self.lab.put(json.dumps(changed).encode())
        with self.lab.queue._transaction() as db:
            db.execute("UPDATE prospective_public_v1 SET result=? WHERE intent=?",
                       (pin, self.identifier))
        with self.assertRaisesRegex(ValueError, "frozen plan"):
            read(self.lab, self.identifier)

    def test_before_freeze_and_embargo(self):
        with patch("prospective_plan._now", return_value=self.start):
            with self.assertRaisesRegex(ValueError, "future"):
                freeze(self.lab, self.identifier, self.start, self.end)
        with patch("prospective_plan._now", return_value=1):
            begin = 1735689600000 + 403 * self.period
            with self.assertRaisesRegex(ValueError, "embargo"):
                freeze(self.lab, self.identifier, begin, begin + self.period)
