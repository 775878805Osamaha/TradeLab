import json
from datetime import datetime, timedelta
import unittest
from pathlib import Path
from tempfile import TemporaryDirectory

from engine_compare import make_trace
from freqtrade_lab_export import compare_pinned, export
from market_data import load_dataset
from pine_runtime import Bar, PineRuntime
from test_local_worker import sample_for_api


class FreqtradeExportTests(unittest.TestCase):
    def setUp(self):
        self.temp = TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.source, self.manifest = sample_for_api(self.root)
        self.audit = load_dataset(self.source,self.manifest).receipt
        self.pins = {"source_sha256":self.audit["sha256"],
                     "manifest_sha256":self.audit["manifest_sha256"],"study_bars":500}
        self.dest = self.root / "export"

    def send(self, **overrides):
        return export(self.source,self.manifest,self.dest,**(self.pins|overrides))

    def trace(self,name,*,data_id=None,start=None,fee=10,events=None):
        return make_trace(
            engine={"name":name,"version":"1"},data_sha256=data_id or self.audit["sha256"],
            strategy_sha256="a"*64,
            source=dict(provider="binance",symbol="BTCUSDT",timeframe="1m",
                        scope="spot",price_basis="trade"),
            window=dict(start=start or self.audit["first_open"],end=self.audit["last_close_exclusive"]),
            execution=dict(fill_model="next-open",fee_bps=fee,spread_bps=0,slippage_bps=0,
                           initial_cash=1000,quote_currency="USDT",size_model_sha256="b"*64,
                           risk_policy_sha256="c"*64,contract_sha256="d"*64),
            events=[self.bar()] if events is None else events)

    def bar(self):
        return dict(at=self.audit["first_open"],type="bar",open=10,high=12,low=9,
                    close=11,volume=1)

    def test_portable_data_order_and_exclusive_directory(self):
        receipt=self.send()
        rows=json.loads((self.dest/receipt["data_file"]).read_text())
        self.assertEqual(receipt["data_file"],"BTC_USDT-1m.json")
        self.assertEqual(rows[0],[1735689600000,10,12,9,11,1])
        self.assertEqual(rows[1][0]-rows[0][0],60000)
        self.assertEqual(len(rows),400)
        with self.assertRaises(FileExistsError):
            self.send()

    def test_reject_mismatched_owner_pins_or_wrong_split(self):
        for invalid in ({"source_sha256":"a"*64},{"manifest_sha256":"b"*64},{"study_bars":501+1}):
            with self.subTest(invalid=invalid), self.assertRaisesRegex(ValueError,"development"):
                self.send(**invalid)
        self.assertFalse(self.dest.exists())

    def test_comparison_pins_data_source_window_and_first_difference(self):
        pin=self.send()["receipt_sha256"]
        left=self.trace("TradeLab")
        right=self.trace("freqtrade")
        report=compare_pinned(self.dest,left,right,receipt_sha256=pin)
        self.assertEqual(report["status"],"matched_observed_events")
        self.assertFalse(report["full_parity_certified"])
        self.assertEqual(report["pinned_candle_evidence"],
                         {"export_rows": 400, "left": 1, "freqtrade": 1})
        self.assertIsNone(report["first_difference_category"])
        mismatch=compare_pinned(self.dest,left,self.trace("freqtrade",fee=20),receipt_sha256=pin)
        self.assertEqual(mismatch["first_divergence"]["field"],"execution.fee_bps")
        self.assertEqual(mismatch["first_difference_category"], "cost_configuration")
        with self.assertRaisesRegex(ValueError,"scoped"):
            compare_pinned(self.dest,left,self.trace("freqtrade",data_id="e"*64),receipt_sha256=pin)
        with self.assertRaisesRegex(ValueError,"Freqtrade right"):
            compare_pinned(self.dest,left,left,receipt_sha256=pin)
        with self.assertRaisesRegex(ValueError,"pin"):
            compare_pinned(self.dest,left,right,receipt_sha256="f"*64)

    def test_even_two_resealed_identical_false_candles_cannot_match_pinned_export(self):
        pin = self.send()["receipt_sha256"]
        row = self.bar()
        for alteration, error in (
            ({"close": "11.0000000000000001"}, "close differs"),
            ({"volume": 2}, "volume differs"),
            ({"at": (datetime.fromisoformat(row["at"]) +
                     timedelta(seconds=1)).isoformat()}, "timestamp absent"),
        ):
            events = [row | alteration]
            with self.subTest(alteration=alteration), self.assertRaisesRegex(ValueError, error):
                compare_pinned(self.dest, self.trace("TradeLabPine", events=events),
                               self.trace("freqtrade", events=events), receipt_sha256=pin)
        duplicate = [row, row]
        with self.assertRaisesRegex(ValueError, "repeated"):
            compare_pinned(self.dest, self.trace("TradeLabPine", events=duplicate),
                           self.trace("freqtrade", events=duplicate), receipt_sha256=pin)

    def test_actual_pine_ohlcv_observations_bind_to_independent_export_fixture(self):
        pin = self.send()["receipt_sha256"]
        frame = 60_000
        script = ('//@version=6\nindicator("Input evidence")\n'
                  'plot(open)\nplot(high)\nplot(low)\nplot(close)\nplot(volume)\n')
        runtime = PineRuntime(script)
        left_events, right_events = [], []
        fields = ("open", "high", "low", "close", "volume")
        source = load_dataset(self.source, self.manifest)
        for candle in source.bars:
            t = int(candle.time.timestamp()) * 1000
            values = [getattr(candle, fld) for fld in fields]
            tick = runtime.step(Bar(t, t + frame, *values))
            at = candle.time.isoformat()
            observed = [row[1] for row in tick.plots]
            left_events.append(dict(at=at, type="bar", **dict(zip(fields, observed))))
            right_events.append(dict(at=at, type="bar", **dict(zip(fields, values))))
        # Right-side schema fixture only, not a Freqtrade executable run.
        result = compare_pinned(self.dest, self.trace("TradeLabPine", events=left_events),
                                self.trace("freqtrade", events=right_events),
                                receipt_sha256=pin)
        self.assertEqual(result["pinned_candle_evidence"],
                         {"export_rows": 400, "left": 400, "freqtrade": 400})
        self.assertEqual(result["events_compared"], 400)
        self.assertEqual(result["observed_stages"], ["bar"])
        self.assertIs(result["full_parity_certified"], False)

    def test_pinned_partial_observation_distinguishes_cost_from_fill_difference(self):
        pin = self.send()["receipt_sha256"]
        f = dict(at=self.audit["first_open"], type="entry", price=10, quantity=1,
                 execution_cost="0.01")
        left = self.trace("TradeLabPine", events=[self.bar(), f])
        for alteration, expected in (
            ({"execution_cost": "0.02"}, "cost_observation"),
            ({"price": "10.01", "execution_cost": "0.02"},
             "other_observation_or_configuration"),
        ):
            right = self.trace("freqtrade", events=[self.bar(), f | alteration])
            result = compare_pinned(self.dest, left, right, receipt_sha256=pin)
            self.assertEqual(result["status"], "divergent")
            self.assertEqual(result["first_difference_category"], expected)
            self.assertIs(result["full_parity_certified"], False)
            self.assertIs(result["paper_or_live_activation"], False)
        sparse = self.trace("freqtrade", events=[f])
        result = compare_pinned(self.dest, left, sparse, receipt_sha256=pin)
        self.assertEqual(result["pinned_candle_evidence"]["freqtrade"], 0)

    def test_tampered_file_detected(self):
        r=self.send()
        file=self.dest/r["data_file"]
        file.write_bytes(file.read_bytes()+b"\n")
        with self.assertRaisesRegex(ValueError,"candles"):
            compare_pinned(self.dest,self.trace("TradeLab"),self.trace("freqtrade"),
                           receipt_sha256=r["receipt_sha256"])


if __name__=="__main__":
    unittest.main()
