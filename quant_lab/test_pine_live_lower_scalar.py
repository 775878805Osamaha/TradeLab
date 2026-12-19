"""Actual observation edges for bounded fixed-grid realtime lower scalars."""
import unittest

from pine_feed_context import FeedIdentity, RequestContext, RequestObservation
from pine_frontend import PineError
from pine_runtime import Bar, PineRuntime

M = 60_000


def row(start, end, value):
    return Bar(start * M, end * M, value, value, value, value, 1)


def plots(result):
    return tuple(value for _, value in result.plots)


SOURCE = """indicator("Witness lower-frame observations")
plot(request.security("X:B","2",close,lookahead=barmerge.lookahead_on))
plot(request.security("X:B","2",close,lookahead=barmerge.lookahead_off))
plot(request.security("X:B","2",close[1]))
plot(request.security("X:B","2",close,gaps=barmerge.gaps_on))
plot(request.security("X:B","2",time))
"""
GRID = (row(0, 2, 21), row(2, 4, 36), row(6, 8, 91), row(8, 10, 602))
PEER = FeedIdentity("X:B", 2 * M)


class PineLiveLowerScalar(unittest.TestCase):
    def test_both_lookahead_modes_use_only_current_observation(self):
        for version in (5, 6):
            with self.subTest(version=version):
                code = f"//@version={version}\n{SOURCE}"
                args = dict(chart_symbol="X:A", chart_timeframe="4", feeds={("X:B","2"): GRID})
                hist, live, replay = (PineRuntime(code, **args) for _ in range(3))
                rt = RequestContext("realtime")

                # Historical first and last intrabar differ; realtime does not
                # expose the first/last historical selector as a lookahead.
                for left, right, closed in (
                    (0,4,(21,36,21,36,2*M)), (4,8,(91,91,36,91,6*M)),
                ):
                    chart=row(left,right,10)
                    self.assertEqual(plots(hist.step(chart)), closed)
                    self.assertEqual(plots(replay.step(chart,mode="replay")), closed)
                events = (
                    # Chart, observation time, explicit active bar, expected.
                    ((0,4), 1, None, (None,None,None,None,None)),
                    ((0,4), 2, row(2,4,29), (29,29,21,21,2*M)),
                    # At the chart close this next chart's preview is in
                    # scope for the provider, but never this completed chart.
                    ((0,4), 4, row(4,6,777), (36,36,21,36,2*M)),
                    # Sparse archive: no first intrabar, no manufactured row.
                    ((4,8), 5, None, (36,36,21,None,2*M)),
                    ((4,8), 7, row(6,8,80), (80,80,36,None,6*M)),
                    ((4,8), 8, row(8,10,888), (91,91,36,91,6*M)),
                    ((8,12), 9, row(8,10,601), (601,601,91,None,8*M)),
                )
                for (left,right), at, quote, expected in events:
                    got=live.step(
                        row(left,right,10), mode="realtime", confirmed=at==right,
                        request_context=rt,
                        request_observation=RequestObservation(at*M, {PEER:quote} if quote else {}),
                    )
                    self.assertEqual(plots(got), expected)
                self.assertEqual(live.count,2)

    def test_bad_preview_grid_fails_before_committing_and_retries(self):
        code = "//@version=6\n" + SOURCE
        rt = RequestContext("realtime")
        live = PineRuntime(code, chart_symbol="X:A", chart_timeframe="4",
                           feeds={("X:B","2"): GRID})
        for bad in (row(1,3,500), row(2,3,501)):
            with self.assertRaisesRegex(PineError, "preview is off"):
                live.step(row(0,4,10), mode="realtime", confirmed=False,
                          request_context=rt,
                          request_observation=RequestObservation(2*M,{PEER:bad}))
            self.assertEqual(live.count,0)
            self.assertIsNone(live.pending)
        self.assertEqual(plots(live.step(
            row(0,4,10), mode="realtime", request_context=rt,
            request_observation=RequestObservation(4*M),
        )), (36,36,21,36,2*M))

    def test_caller_and_aux_ownership_against_wrong_symbol_and_future_window(self):
        code = "//@version=6\n" + SOURCE
        feeds = {("X:B","2"): GRID, ("X:C","2"):(row(0,2,666),)}
        live = PineRuntime(code, chart_symbol="X:A", chart_timeframe="4", feeds=feeds)
        rt = RequestContext("realtime")
        with self.assertRaisesRegex(PineError, "out of scope"):
            live.step(row(0,4,10), mode="realtime", confirmed=False,
                      request_context=rt,
                      request_observation=RequestObservation(M,{PEER:row(2,4,900)}))
        self.assertIsNone(live.pending)
        self.assertEqual(live.count,0)
        for chart in (row(1,5,10), row(0,2,10)):
            with self.assertRaisesRegex(PineError, "aligned fixed grids"):
                live.step(chart, mode="realtime", confirmed=False, request_context=rt,
                          request_observation=RequestObservation(M))
            self.assertIsNone(live.pending)
        self.assertEqual(plots(live.step(
            row(0,4,10), mode="realtime", confirmed=False, request_context=rt,
            request_observation=RequestObservation(M,{FeedIdentity("X:C",2*M):row(0,2,501)}),
        )), (None,None,None,None,None))
        self.assertEqual(plots(live.step(
            row(0,4,10), mode="realtime", request_context=rt,
            request_observation=RequestObservation(4*M),
        )), (36,36,21,36,2*M))

    def test_computed_and_observed_routes_remain_fail_closed(self):
        def run(source, **kwargs):
            vm = PineRuntime("//@version=6\n" + source, chart_symbol="X:A",
                             chart_timeframe="4", **kwargs)
            return vm.step(row(0,4,10), mode="realtime",
                           request_context=RequestContext("realtime"),
                           request_observation=RequestObservation(4*M))
        computed = 'indicator("Calculated")\nplot(request.security("X:B","2",close+1))'
        with self.assertRaisesRegex(PineError, "raw fields only"):
            run(computed, feeds={("X:B","2"):GRID})
        with self.assertRaisesRegex(PineError, "aligned fixed grids"):
            run(SOURCE, observed_feeds={("X:B","2"):(row(1,3,20),)})
        with self.assertRaisesRegex(PineError, "aligned fixed grids"):
            run(SOURCE, feeds={("X:B","2"):GRID}, observed_chart=True)
