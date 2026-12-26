from dataclasses import replace
from datetime import datetime, timedelta, timezone
import random
import unittest

from ict_research import FEATURES, Spec, report, signals
from market_data import Dataset, MarketBar

BASE = datetime(2025,1,1,tzinfo=timezone.utc)
STEP = timedelta(minutes=1)


def dataset(ohlc, symbol="ETHUSDT", *, cutoff=None):
    bars = tuple(MarketBar(BASE+i*STEP,*row,1.,BASE+(i+1)*STEP) for i,row in enumerate(ohlc))
    return Dataset(bars,{"schema":"tradelab.market-data.audit.v1","provider":"binance",
            "scope":{"market":"spot"},"price_basis":"last_trade","symbol":symbol,"timeframe":"1m",
            "sha256":"a"*64,"manifest_sha256":"b"*64,"bar_count":len(bars),
            "extracted_at":(cutoff or BASE+len(bars)*STEP).isoformat()})


def generated(seed,n=400):
    r = random.Random(seed)
    prior = 100.
    rows = []
    for _ in range(n):
        op = prior+r.uniform(-1.2,1.2)
        close = op+r.uniform(-5.,5.)
        rows.append((op,max(op,close)+r.random(),min(op,close)-r.random(),close))
        prior = max(95.,close)
    return rows


class ICTResearchTests(unittest.TestCase):
    def test_each_feature_is_nonempty_and_prefix_invariant(self):
        asset, benchmark = generated(11),generated(29)
        complete = signals(dataset(asset),dataset(benchmark,"BTCUSDT"))
        self.assertEqual(set(FEATURES),{e.feature for e in complete})
        self.assertEqual(len(complete),len(set(complete)))
        for n in (8,18,53,118,399):
            a,b=dataset(asset[:n]),dataset(benchmark[:n],"BTCUSDT")
            expected=tuple(e for e in complete if e.observation_index<n)
            self.assertEqual(expected,signals(a,b))
        with self.assertRaises(AttributeError):
            complete[0].feature = "mutated"

    def test_exact_fvg_requires_third_closed_bar(self):
        a=[(105,108,100,106),(108,115,107,114),(116,118,110,117)]
        market=dataset(a)
        bench=dataset(a,"BTCUSDT")
        self.assertEqual(signals(dataset(a[:2]),dataset(a[:2],"BTCUSDT")),())
        events=signals(market,bench)
        found=next(e for e in events if e.feature=="FVG")
        self.assertEqual((found.low,found.high),(108,110))
        self.assertEqual(found.confirmed_at,BASE+3*STEP)

    def test_sweep_cannot_use_unconfirmed_pivot(self):
        a=[(100,102,95,100),(101,105,94,100),(100,110,92,100),
           (101,103,95,102),(102,105,97,101),(102,112,94,109)]
        bench=generated(5,len(a))
        ev=signals(dataset(a),dataset(bench,"BTCUSDT"),spec=Spec(pivot_radius=2))
        sweeps=[e for e in ev if e.feature=="LIQUIDITY_SWEEP"]
        self.assertEqual([(e.observation_index,e.reference_index,e.direction) for e in sweeps],
                         [(5,2,"bearish")])
        self.assertEqual(sweeps[0].confirmed_at,BASE+6*STEP)

    def test_requires_audited_aligned_grid_no_future_or_duplicates(self):
        rows = generated(11,20)
        a = dataset(rows)
        b = dataset(rows,"BTCUSDT")
        with self.assertRaisesRegex(ValueError,"future"):
            signals(dataset(rows,cutoff=BASE+19*STEP),b)
        with self.assertRaisesRegex(ValueError,"duplicates?"):
            signals(replace(a,bars=(*a.bars[:2],*a.bars[1:2],*a.bars[3:])),b)
        wrong_receipt={**b.receipt,"scope":{"market":"futures"}}
        with self.assertRaisesRegex(ValueError,"audited Binance Spot"):
            signals(a,replace(b,receipt=wrong_receipt))
        subset = replace(b,bars=b.bars[1:],receipt={**b.receipt,"bar_count":19})
        with self.assertRaisesRegex(ValueError,"grids"):
            signals(a,subset)
        with self.assertRaisesRegex(ValueError,"distinct"):
            signals(a,a)

    def test_next_open_and_conservative_unfinished_position(self):
        a=[(105,108,100,106),(108,115,107,114),(116,118,110,117),
           (130,132,105,113),(123,135,104,111)]
        def result(n, hold):
            return report(dataset(a[:n]),dataset(a[:n],"BTCUSDT"),
                          spec=Spec(hold_bars=hold))["diagnostics"]["FVG"]
        waiting=result(3,1)
        self.assertTrue(waiting["unfilled_at_last_close"])
        self.assertEqual(waiting["closed_count"],0)
        opened=result(4,1)
        self.assertEqual(opened["open_at_cutoff"]["entry_at"],BASE+3*STEP)
        self.assertEqual(opened["open_at_cutoff"]["entry_open"],130)
        finished=result(5,1)["closed_trades"][0]
        self.assertEqual((finished["source_event_index"],finished["due_exit_index"]),(2,4))
        self.assertEqual(finished["exit_at"],BASE+4*STEP)
        self.assertAlmostEqual(finished["net_return"],123*(1-.0015)/(130*(1+.0015))-1)


if __name__ == "__main__":
    unittest.main()
