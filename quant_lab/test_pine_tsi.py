from fractions import Fraction
import unittest

from pine_feed_context import RequestContext, RequestObservation
from pine_frontend import PineError
from pine_replay_session import PineReplaySession, ReplayScript
from pine_runtime import Bar, PineRuntime


MINUTE = 60_000
CLOSES = (11,11,14,8,7,16,17,11,24,10,3,10,11,5,20,19,19,1)


def source(version, body='plot(ta.tsi(close,2,5))'):
    return f'//@version={version}\nindicator("True strength")\n{body}'


def candles(width=MINUTE):
    return tuple(Bar(i*width,(i+1)*width,7,max(7,c),min(7,c),c,1)
                 for i,c in enumerate(CLOSES))


def expected(values, short=2, long=5):
    values = list(values)
    out = [None]
    smooths = [None]*4
    for before, after in zip(values,values[1:]):
        if before is None or after is None:
            out.append(None)
            continue
        delta = Fraction(after-before)
        previous_signed,previous_absolute = delta,abs(delta)
        for j,n in enumerate((long,short)):
            share = Fraction(2,n+1)
            ps,pa = smooths[j], smooths[j+2]
            previous_signed = previous_signed if ps is None else ps + share*(previous_signed-ps)
            previous_absolute = previous_absolute if pa is None else pa + share*(previous_absolute-pa)
            smooths[j], smooths[j+2] = previous_signed,previous_absolute
        out.append(float(previous_signed/previous_absolute) if previous_absolute else None)
    return out


class PineTSITest(unittest.TestCase):
    def assert_same_numbers(self,actual,oracle):
        self.assertEqual(len(actual),len(oracle))
        for index,(got,expect) in enumerate(zip(actual,oracle)):
            if expect is None:
                self.assertIsNone(got,f"index {index}")
            else:
                self.assertAlmostEqual(got,expect,places=13,msg=f"index {index}")
                self.assertGreaterEqual(got,-1)
                self.assertLessEqual(got,1)

    def test_exact_formula_and_local_sparse_profile_in_v5_and_v6(self):
        for version in (5,6):
            dense = PineRuntime(source(version))
            self.assert_same_numbers([dense.step(bar).plots[0][1] for bar in candles()],expected(CLOSES))
            sparse = PineRuntime(source(version, 'plot(ta.tsi(bar_index % 7 == 4 ? na : close,2,5))'))
            values = (None if i % 7 == 4 else x for i,x in enumerate(CLOSES))
            self.assert_same_numbers([sparse.step(bar).plots[0][1] for bar in candles()],expected(values))

    def test_provisional_revisions_and_replay_restore(self):
        for version in (5,6):
            plain = PineRuntime(source(version))
            revised = PineRuntime(source(version))
            for bar in candles():
                preview = Bar(bar.time,bar.time_close,7,7,7,7,0)
                for _ in range(2):
                    revised.step(preview,mode="realtime",confirmed=False)
                self.assertEqual(revised.step(bar,mode="realtime",confirmed=True),
                                 plain.step(bar,mode="realtime",confirmed=True))
            replayed = PineRuntime(source(version),chart_symbol="X:A",chart_timeframe="1")
            rows = candles()
            reference = [replayed.step(bar,mode="replay",dataset_last=i==len(rows)-1)
                         for i,bar in enumerate(rows)]
            session = PineReplaySession(rows,[ReplayScript("tsi",source(version))],
                                        symbol="X:A",timeframe="1",stride=8)
            for cursor in (18,8,*range(9,19)):
                self.assertEqual(session.seek(cursor).scripts[0][1],reference[cursor-1])

    def test_confirmed_remote_feed_and_no_future_projection(self):
        remote = candles(2*MINUTE)
        truth = expected(CLOSES)
        for version in (5,6):
            runtime = PineRuntime(source(version,
                'plot(request.security("X:B","2",(ta.tsi(close,2,5)+0)[1],lookahead=barmerge.lookahead_on))'),
                feeds={("X:B","2"):remote},chart_symbol="X:A",chart_timeframe="1")
            ctx = RequestContext("realtime")
            got = []
            for i in range(2*len(remote)):
                bar = Bar(i*MINUTE,(i+1)*MINUTE,999,999,999,999,5)
                tick = runtime.step(bar,mode="realtime",request_context=ctx,
                    request_observation=RequestObservation(bar.time_close))
                got.append(tick.plots[0][1])
            self.assert_same_numbers(got,[truth[i//2-1] if i>=2 else None for i in range(len(got))])

    def test_bounds_and_types(self):
        for args in ('close,0,5','close,2,10001','close,true,5','close,2.0,5','"text",2,5'):
            with self.subTest(args=args), self.assertRaises(PineError):
                PineRuntime(source(6,f'plot(ta.tsi({args}))')).step(candles()[0])
