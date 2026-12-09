import unittest
from pine_session_feed import ObservedTimeframeFeed, ObservedValue, session_groups
from pine_runtime import Bar, PineRuntime, PineError

M=60000
H=60*M

def bar(a,b,p=10):
    return Bar(a*M,b*M,p,p+1,p-1,p,3)

def script(body):
    return '//@version=6\nindicator("session boundaries")\n'+body

class SessionTests(unittest.TestCase):
    def test_explicit_session_resampling_keeps_short_bar_without_filling_weekend(self):
        rows=[bar(17,77),bar(77,137),bar(137,167),bar(5000,5060)]
        groups=session_groups(rows,[(17*M,167*M),(5000*M,5060*M)],H,2*H)
        self.assertEqual(groups,((rows[0],rows[1]),(rows[2],),(rows[3],)))
        with self.assertRaisesRegex(ValueError,"do not cover"):
            session_groups([rows[0],rows[2],rows[3]],[(17*M,167*M),(5000*M,5060*M)],H,2*H)

    def test_short_bar_confirms_at_actual_close_and_gap_has_no_sample(self):
        f=ObservedTimeframeFeed(2*H,(ObservedValue(15*M,135*M,10),
                                      ObservedValue(135*M,165*M,20),
                                      ObservedValue(500*M,620*M,30)))
        self.assertEqual(f.security(75*M,135*M,H,gaps="on"),10)
        self.assertEqual(f.security(135*M,165*M,H,gaps="on"),20)
        self.assertIsNone(f.security(166*M,226*M,H,gaps="on"))
        self.assertEqual(f.security(166*M,226*M,H),20)
        self.assertEqual(f.security(500*M,560*M,H,lookahead="on",offset=1),20)
        with self.assertRaisesRegex(ValueError,"expose future"):
            f.security(500*M,560*M,H,lookahead="on")

    def test_chart_and_peer_different_sessions_same_nominal_resolution(self):
        chart=[bar(17,77),bar(77,107),bar(500,560)]
        peer=[bar(25,85,11),bar(85,103,22),bar(515,575,33)]
        r=PineRuntime(script('plot(time_close(timeframe.period))\nplot(request.security("Q:Y","60",close, gaps=barmerge.gaps_on))\n'),
              chart_symbol="Q:X",chart_timeframe="60",
              observed_feeds={("Q:X","60"):chart,("Q:Y","60"):peer})
        values=[[x[1] for x in r.step(b).plots] for b in chart]
        self.assertEqual(values,[[77*M,None],[107*M,22],[560*M,None]])

    def test_child_context_expression_and_lagged_ha(self):
        chart=[bar(0,60,10),bar(60,90,20),bar(500,560,30),bar(560,620,40)]
        remote=[bar(0,90,16),bar(500,620,35)]
        body='''s = request.security("Q:X","120",close+1,gaps=barmerge.gaps_on)
t = request.security(ticker.heikinashi("Q:X"),"120",close[1]+1,lookahead=barmerge.lookahead_on)
plot(s)
plot(t)
'''
        r=PineRuntime(script(body),chart_symbol="Q:X",chart_timeframe="60",observed_chart=True,
                      observed_feeds={("Q:X","120"):remote})
        rows=[[x[1] for x in r.step(b).plots] for b in chart]
        self.assertEqual(rows,[[None,None],[17,None],[None,17],[36,17]])

    def test_lower_tf_does_not_read_partial_bars_or_invent_missing(self):
        f=ObservedTimeframeFeed(30*M,[ObservedValue(17*M,47*M,1),ObservedValue(47*M,62*M,2)])
        self.assertEqual(f.lower_tf(17*M,54*M,H),(1,))
        self.assertEqual(f.lower_tf(17*M,62*M,H),(1,2))
        self.assertEqual(f.lower_tf(400*M,430*M,H),())
        with self.assertRaisesRegex(ValueError,"overlapping"):
            ObservedTimeframeFeed(H,[ObservedValue(17*M,60*M,1),ObservedValue(59*M,73*M,2)])
