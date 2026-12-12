from dataclasses import replace
from datetime import datetime, timezone
import csv
from hashlib import sha256
from importlib.util import find_spec
import json
from pathlib import Path
import random
from tempfile import TemporaryDirectory
import unittest

from desk_portfolio import PortfolioInput, run_diagnostic
from portfolio_research import AllocationBlocked


def make_sample(root, symbol, seed, n=400, offset=0):
    """Deterministic test fixture only; not performance evidence."""
    rng = random.Random(seed)
    path = root / (symbol + ".csv")
    price = 100.
    with path.open("x", newline="") as f:
        w = csv.writer(f)
        for i in range(n):
            opened = 1735689600000 + (i + offset) * 60_000
            close = price * (1 + rng.uniform(-.008, .008))
            w.writerow([opened, price, max(price, close)*1.001, min(price, close)*.999,
                        close, 10, opened+59999, 1000, 2, 10, 1000, 0])
            price = close
    source_sha = sha256(path.read_bytes()).hexdigest()
    meta = root / (symbol + ".json")
    meta.write_text(json.dumps({"provider":"binance","symbol":symbol,"timeframe":"1m",
        "format":"binance_klines_csv","timestamp_unit":"ms","sha256":source_sha,
        "extracted_at":datetime(2025,2,1,tzinfo=timezone.utc).isoformat()}))
    return PortfolioInput(path,meta,source_sha,sha256(meta.read_bytes()).hexdigest())


class DeskPortfolioTests(unittest.TestCase):
    def test_owner_pins_and_exact_partition_required(self):
        with TemporaryDirectory() as temp:
            root=Path(temp)
            a=make_sample(root,"BTCUSDT",1)
            b=make_sample(root,"ETHUSDT",2)
            c=make_sample(root,"SOLUSDT",3,n=401)
            with self.assertRaisesRegex(AllocationBlocked,"owner-pinned"):
                run_diagnostic(a, [], study_bars=500)
            with self.assertRaisesRegex(AllocationBlocked,"pinned"):
                run_diagnostic(a, [replace(b, manifest_sha256="0"*64)], study_bars=500)
            with self.assertRaisesRegex(AllocationBlocked,"pinned"):
                run_diagnostic(a, [c], study_bars=500)

    @unittest.skipUnless(find_spec("skfolio"),"optional skfolio absent")
    def test_same_train_validation_partition_and_no_permissions(self):
        with TemporaryDirectory() as temp:
            root=Path(temp)
            a=make_sample(root,"BTCUSDT",1)
            b=make_sample(root,"ETHUSDT",2)
            r=run_diagnostic(a,[b],study_bars=500)
            self.assertEqual((r["train"]["bars"],r["evaluation"]["optimized"]["bars"]),(300,100))
            self.assertFalse(r["execution_allowed"])
            self.assertFalse(r["risk_approval"])
            self.assertFalse(r["final_holdout_used"])
            self.assertEqual({x["data_sha256"] for x in r["allocations"]}, {a.csv_sha256,b.csv_sha256})
            c=make_sample(root,"SOLUSDT",3,offset=1)
            with self.assertRaisesRegex(AllocationBlocked,"close grid"):
                run_diagnostic(a,[c],study_bars=500)
