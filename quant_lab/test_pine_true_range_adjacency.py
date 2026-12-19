import unittest

from pine_feed_context import RequestContext, RequestObservation
from pine_frontend import PineError
from pine_replay_session import PineReplaySession, ReplayScript
from pine_runtime import Bar, PineRuntime


MINUTE = 60_000
CLOSES = (10, 50, 20, 9, 11, 88, 10, 19, 52, 8, 49, 23)
BODY = '''
calc(bool allow) =>
    ta.tr(handle_na=allow)
plot(bar_index % 2 == 0 ? calc(true) : na, "selected")
plot(ta.tr, "variable")
plot(bar_index % 3 != 1 ? ta.tr(false) : na, "strict")
plot(bar_index % 3 != 0 ? calc(false) : na, "selected strict")
'''


def source(version, body=BODY):
    return f'//@version={version}\nindicator("Confirmed true range")\n{body}'


def bars(width=MINUTE):
    return tuple(Bar(i * width, (i+1) * width, c, c+1, c-1, c, 1)
                 for i,c in enumerate(CLOSES))


def true_range(seq, i, fallback=False):
    if i == 0:
        return seq[i].high-seq[i].low if fallback else None
    now, prev = seq[i], seq[i-1].close
    return max(now.high-now.low, abs(now.high-prev), abs(now.low-prev))


class PineTrueRangeAdjacencyTest(unittest.TestCase):
    def test_chart_adjacency_not_last_call_site_across_v5_v6(self):
        rows = bars()
        for version in (5,6):
            runtime = PineRuntime(source(version))
            for i, row in enumerate(rows):
                result = dict(runtime.step(row).plots)
                expected = true_range(rows, i)
                self.assertEqual(result, {
                    "selected": true_range(rows,i,True) if i%2==0 else None,
                    "variable": expected,
                    "strict": expected if i%3!=1 else None,
                    "selected strict": expected if i%3!=0 else None,
                })
                if i == 2:
                    self.assertEqual(result['selected'],31)

    def test_provisional_updates_and_checkpoint_rewind(self):
        rows = bars()
        for version in (5,6):
            script = source(version)
            revised, plain = PineRuntime(script), PineRuntime(script)
            for row in rows:
                transient=Bar(row.time,row.time_close,row.open,row.open,row.open,row.open,0)
                for _ in range(2):
                    revised.step(transient, mode="realtime", confirmed=False)
                self.assertEqual(revised.step(row, mode="realtime", confirmed=True),
                                 plain.step(row, mode="realtime", confirmed=True))
            runtime = PineRuntime(script,chart_symbol="X:A",chart_timeframe="1")
            continuous = [runtime.step(row,mode="replay",dataset_last=i==len(rows)-1)
                          for i,row in enumerate(rows)]
            session = PineReplaySession(rows,[ReplayScript("tr",script)],
                                        symbol="X:A",timeframe="1",stride=8)
            for target in (12,8,9,10,11,12,5,12):
                self.assertEqual(session.seek(target).scripts[0][1],continuous[target-1])

    def test_conditional_remote_uses_its_own_prior_confirmed_chart_bar(self):
        peer = bars(2 * MINUTE)
        for version in (5,6):
            script = source(version, '''
f() => bar_index%2==0 ? ta.tr(handle_na=true) : na
plot(request.security("X:B","2",f()[1],lookahead=barmerge.lookahead_on))
''')
            runtime = PineRuntime(script,feeds={("X:B","2"):peer},
                                  chart_symbol="X:A",chart_timeframe="1")
            context = RequestContext("realtime")
            for i in range(2*len(peer)):
                bar=Bar(i*MINUTE,(i+1)*MINUTE,999,999,999,999,5)
                tick=runtime.step(bar,mode="realtime",request_context=context,
                    request_observation=RequestObservation(bar.time_close))
                prior = i//2-1
                expected=true_range(peer,prior,True) if prior>=0 and prior%2==0 else None
                self.assertEqual(tick.plots[0][1],expected)

    def test_reject_invalid_named_or_positional_flags(self):
        for expression in ('ta.tr(handle_na=1)', 'ta.tr()', 'ta.tr(ignore_na=true)'):
            with self.subTest(expression=expression), self.assertRaises(PineError):
                PineRuntime(source(6,f'plot({expression})')).step(bars()[0])
