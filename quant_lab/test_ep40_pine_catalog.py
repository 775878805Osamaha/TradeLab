"""Exercise the same Dart catalog literals the embedded Pine worker receives."""
import statistics
import unittest
from dataclasses import replace

from pine_frontend import PineError
from pine_replay_checkpoint import capture, restore
from pine_runtime import Bar, PineRuntime
from qualify_chart_studies import catalog_engine

CALLS = (
    ('[base, upper, lower]', 'ta.bb(close, 5, 2)', 'ta.bb(mult=2,length=5,series=close)'),
    ('width', 'ta.bbw(close, 5, 2)', 'ta.bbw(close, mult=2, length=5)'),
    ('[pos, neg, adx]', 'ta.dmi(3, 2)', 'ta.dmi(adxSmoothing=2, diLength=3)'),
    ('[lineST, direction]', 'ta.supertrend(2.0, 3)', 'ta.supertrend(atrPeriod=3, factor=2.0)'),
    ('tsi', 'ta.tsi(close, 2, 4)', 'ta.tsi(long_length=4,source=close,short_length=2)'),
)


def program(version, named):
    rows = [f'//@version={version}', 'indicator("Named parameters")']
    for target, plain, reordered in CALLS:
        rows.append(f"{target} = {reordered if named else plain}")
    rows.extend(f'plot({x})' for x in 'base upper lower width pos neg adx lineST direction tsi'.split())
    return '\n'.join(rows)


def bars():
    for i in range(96):
        v = 110 + (i * 7) % 11 + (i % 3) / 4
        yield Bar(i*180000, (i+1)*180000, v-.5, v+4, v-2, v, i+5)


class PineCatalogTests(unittest.TestCase):
    def test_named_calls_match_positional_during_warmup_live_and_after_restore(self):
        for version in (5, 6):
            plain = PineRuntime(program(version, False))
            replay, resumed = [PineRuntime(program(version, True)) for _ in range(2)]
            for i, bar in enumerate(bars()):
                plain.step(replace(bar, close=bar.close+2), mode='realtime', confirmed=False)
                closed = plain.step(bar, mode='realtime', confirmed=True)
                replay.chart_meta['chart.right_visible_bar_time'] = bar.time
                sample = replay.step(bar, mode='replay')
                self.assertEqual(closed.plots, sample.plots, (version, i))
                if i == 49:
                    state = capture(i+1, (('ta', replay),), (('ta', sample, None),))
                    restore(state, i+1, (('ta', resumed),), bar)
                elif i > 49:
                    resumed.chart_meta['chart.right_visible_bar_time'] = bar.time
                    self.assertEqual(resumed.step(bar, mode='replay'), sample)
            self.assertTrue(all(value is not None for _, value in sample.plots))

    def test_no_unknown_duplicate_or_missing_parameters(self):
        for version in (5, 6):
            for expr in ('ta.bbw(close,length=2,series=open,mult=2)', 'ta.bbw(close,mult=2)',
                         'ta.bbw(source=close,length=2,mult=2)', 'ta.tsi(close,3,wrong=2)'):
                with self.subTest(version=version, expr=expr), self.assertRaises(PineError):
                    PineRuntime(f'//@version={version}\nindicator("Bad")\nplot({expr})').step(next(bars()))

    def test_catalog_math_matches_independent_windows(self):
        data = list(bars())
        for n in (2, 5, 20):
            for key in ('mom', 'bbw', 'linreg', 'stdev', 'dev'):
                p = catalog_engine(key, inputs={'Length': n})
                prices = []
                for i, bar in enumerate(data):
                    prices.append(bar.close)
                    out = p.step(bar).plots[0][1]
                    if i < n - (key != 'mom'):
                        self.assertIsNone(out)
                        continue
                    section = prices[-n:]
                    mean = statistics.fmean(section)
                    slope, intercept = statistics.linear_regression(range(n), section)
                    expected = {
                        'mom': prices[-1]-prices[-n-1] if i >= n else None,
                        'bbw': 4*statistics.pstdev(section)/mean,
                        'linreg': slope*(n-1) + intercept,
                        'stdev': statistics.pstdev(section),
                        'dev': statistics.fmean(abs(x-mean) for x in section),
                    }[key]
                    self.assertAlmostEqual(out, expected, delta=1e-10, msg=(key,n,i))
