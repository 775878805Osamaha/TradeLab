"""Opt-in Linux model qualification, no optional skips."""
import json
import math
import random
import resource
from time import perf_counter
import unittest

from conditional_risk import evaluate_development, filtered, regimes, volatility
from test_indicator_reference import candles


def sample():
    rng = random.Random(6)
    prices = [100.]
    for i in range(1599):
        k = (i // 50) % 3
        prices.append(prices[-1] * (1 + rng.gauss((-.008,.0001,.006)[k], (.015,.001,.004)[k])))
    return candles(prices)


class RiskStudyTests(unittest.TestCase):
    def test_prefix_restore_switching(self):
        state = dict(means=[-1,0,1], variances=[.6,.1,.3], prior=[.3,.5,.2],
                     transition=[[.8,.1,.1],[.1,.8,.1],[.1,.2,.7]])
        xs = [.012, -.005, 0, .01, -.001]
        full, _ = filtered(state, xs)
        for end in range(1,len(xs)):
            left, checkpoint = filtered(state, xs[:end])
            right, _ = filtered(json.loads(json.dumps(checkpoint)), xs[end:])
            self.assertEqual(left+right,full)
        perm = [1,2,0]
        swapped = {key:[state[key][j] for j in perm] for key in ("means","variances","prior")}
        swapped["transition"] = [[state["transition"][i][j] for j in perm] for i in perm]
        for a,b in zip(full, filtered(swapped,xs)[0]):
            for k,j in enumerate(perm):
                self.assertAlmostEqual(a[j],b[k])

    def test_reject_bad_input(self):
        for method in (regimes, volatility):
            for data in ([0.]*300, [0.]*299+[math.nan]):
                with self.assertRaises(ValueError):
                    method(data)
        with self.assertRaises(ValueError):
            evaluate_development(sample(), planned_bars=1600)

    def test_real_fit_and_temporal_boundary(self):
        from dataclasses import replace
        bars = sample()
        a = evaluate_development(bars, planned_bars=2000, embargo=3)
        b = evaluate_development(bars[:-1]+(replace(bars[-1], close=bars[-1].close*1.03),),
                                 planned_bars=2000, embargo=3)
        self.assertEqual(len(a["validation_posteriors"]),397)
        self.assertEqual(a["regime"], b["regime"])
        self.assertEqual(a["first_forecast"], b["first_forecast"])
        self.assertEqual(a["validation_posteriors"][:-1], b["validation_posteriors"][:-1])
        self.assertTrue(all(r["status"] in ("ok","unstable")
                            for r in a["first_forecast"]["models"].values()))


if __name__ == "__main__":
    start = perf_counter()
    report = evaluate_development(sample(), planned_bars=2000, embargo=3)
    rows = report.pop("validation_posteriors", [])
    print(json.dumps(dict(report, input="Linux synthetic fixture, seed 6, no trading",
        posteriors=len(rows), elapsed_ms=(perf_counter()-start)*1000,
        peak_rss_kib=resource.getrusage(resource.RUSAGE_SELF).ru_maxrss),
        allow_nan=False, indent=2))


class WarehouseModelTests(unittest.TestCase):
    def test_pinned_development_warehouse(self):
        from conditional_risk import warehouse_risk
        from warehouse import DevelopmentApproval, Warehouse
        from tempfile import TemporaryDirectory
        from pathlib import Path
        from hashlib import sha256
        import csv
        with TemporaryDirectory() as tmp:
            folder = Path(tmp)
            store = Warehouse(folder / "lab")
            source = folder / "test.csv"
            with source.open("w", newline="") as f:
                writer = csv.writer(f)
                for bar in sample():
                    t = int(bar.time.timestamp()*1000)
                    price = format(bar.close, ".10f")
                    writer.writerow([t,price,price,price,price,1,t+3599999,price,1,0,0,0])
            key = sha256(source.read_bytes()).hexdigest()
            manifest = folder / "test.json"
            manifest.write_text(json.dumps(dict(provider="binance", symbol="BTCUSDT",
                timeframe="1h", format="binance_klines_csv", timestamp_unit="ms",
                extracted_at="2025-04-01T00:00:00Z", sha256=key)))
            approval = DevelopmentApproval(key,sha256(manifest.read_bytes()).hexdigest(),2000)
            receipt = store.publish_development(source,manifest,approval=approval)
            with self.assertRaises(ValueError):
                warehouse_risk(store,key,"a"*64)
            report = warehouse_risk(store,key,receipt["receipt_sha256"])
            self.assertEqual(report["training_bars"],1200)
            self.assertEqual(len(report["validation_posteriors"]),400)
            self.assertEqual(report["role"],"research_only")
