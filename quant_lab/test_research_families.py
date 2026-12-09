from datetime import datetime, timedelta, timezone
import math
import unittest

from lab import Idea, signals, simulate
from market_data import Dataset, MarketBar
from research_families import (
    FAMILIES, FamilyIdea, catalog, development_families, positions, simulate_family,
)


START = datetime(2025,1,1,tzinfo=timezone.utc)


def series(length):
    result = []
    for i in range(length):
        start = START+timedelta(hours=i)
        base = 100 + 5*math.sin(i/3) + .02*i
        close = base+2*math.sin(i*1.9)
        result.append(MarketBar(start,base,max(base,close)+.1,min(base,close)-.1,
                                close, 50., start+timedelta(hours=1)))
    return tuple(result)


class FamilyResearchTests(unittest.TestCase):
    def test_preregistered_catalog_and_prefix_invariance(self):
        rows = series(200)
        ideas = catalog()
        self.assertEqual(len(set(ideas)),96)
        for family in FAMILIES:
            self.assertEqual(sum(x.family==family for x in ideas),24)
        for idea in ideas:
            signals_full=positions(rows,idea)
            for end in (7,31,88,144):
                self.assertEqual(signals_full[:end],positions(rows[:end],idea),idea)
        self.assertGreater(len({tuple(positions(rows,i)) for i in ideas}),4)

    def test_terminal_and_next_open_same_as_shared_simulator(self):
        bars=series(36)
        idea=Idea(2,5,0)
        self.assertEqual(simulate(bars,idea,capture=True),
                         simulate(bars,idea,capture=True,targets=signals(bars,idea)))
        with self.assertRaisesRegex(ValueError,"boolean"):
            simulate(bars,idea,targets=[0]*len(bars))
        with self.assertRaisesRegex(ValueError,"boolean"):
            simulate(bars,idea,targets=[True])
        family=FamilyIdea("time_series_momentum",3,2,0.)
        positions_at_close=positions(bars,family)
        snapshot=simulate_family(bars,family,capture=True)
        index=positions_at_close.index(True)
        self.assertEqual(snapshot["events"][0]["at"],bars[index+1].time.isoformat())

    def test_no_approval_or_finalist_crossover(self):
        receipt={"provider":"binance","symbol":"BTCUSDT","timeframe":"1h"}
        data = Dataset(series(400),receipt)
        out=development_families(data,500)
        self.assertEqual((out["train_bars"],out["validation_bars"]),(300,100))
        self.assertEqual(out["variants_tested"],96)
        self.assertFalse(out["risk_approval"])
        self.assertFalse(out["sealed_evaluator_compatible"])
        self.assertIsNone(out["selected"])
        with self.assertRaisesRegex(ValueError,"80%"):
            development_families(Dataset(series(500),receipt),500)


if __name__=="__main__":
    unittest.main()
